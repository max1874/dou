import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

export type Part = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };
export type Link = { url: string; title: string };
export type Step = { name: string; subject: string };
export type HarnessTurn = { prompt: string | Part[]; reply: string };

export type HarnessRequest = {
  system: string;
  history: HarnessTurn[];
  prompt: string | Part[];
  cwd: string;
  env: Record<string, string>;
};

export type HarnessCallbacks = {
  onStart?: (messages: unknown) => void;
  onStepStart?: (step: number) => void;
  onText?: (delta: string) => void;
  onStep?: (step: Step) => void;
  onLink?: (link: Link) => void;
  onModel?: (event: { step: number; ms: number; usage?: Record<string, unknown>; content: string; calls: unknown[]; links: Link[] }) => void;
  onTool?: (event: { step: number; name: string; arguments: string; ms: number; result?: string; error?: string }) => void;
  onSideEffect?: (effect: { tool: string; summary: string; path?: string }) => void;
};

export type HarnessResult = { text: string; links: Link[] };

export type CodexSdkOptions = {
  /** Path or binary name for Codex CLI (default `"codex"`). */
  binary?: string;
  /** Optional model override passed via `-m`. */
  model?: string;
};

const secretEnvPattern = /^(?:DOU_|ASC_P8$|DEEPSEEK_API_KEY$|ANTHROPIC_API_KEY$|GEMINI_API_KEY$|.*(?:_APP_SECRET|_PRIVATE_KEY)$)/iu;

function buildEnv(extra: Record<string, string>): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined || secretEnvPattern.test(k)) continue;
    env[k] = v;
  }
  const userBins = [join(homedir(), ".local/bin"), "/opt/homebrew/bin", "/usr/local/bin"];
  env.PATH = [extra.PATH, ...userBins, env.PATH].filter((p): p is string => Boolean(p)).join(":");
  for (const [k, v] of Object.entries(extra)) {
    if (k !== "PATH") env[k] = v;
  }
  return env;
}

function collectPrompt(request: HarnessRequest, imageDir: string): { text: string; imageFiles: string[] } {
  const imageFiles: string[] = [];
  let imageNumber = 0;
  const materialize = (content: string | Part[], attachCurrent: boolean) => {
    if (typeof content === "string") return content;
    const out: string[] = [];
    for (const part of content) {
      if (part.type === "text") {
        out.push(part.text);
      } else if (part.type === "image_url") {
        const match = /^data:image\/([a-z0-9+.-]+);base64,(.+)$/iu.exec(part.image_url.url);
        if (match) {
          const ext = match[1] === "jpeg" ? "jpg" : match[1]!;
          const file = join(imageDir, `image-${++imageNumber}.${ext}`);
          writeFileSync(file, Buffer.from(match[2]!, "base64"));
          if (attachCurrent) imageFiles.push(file);
          out.push(`[Attached image: ${file}]`);
        }
      }
    }
    return out.join("\n");
  };

  const sections: string[] = [
    "## System instructions",
    request.system,
  ];
  if (request.history.length) {
    sections.push("## Conversation history");
    for (const turn of request.history) {
      sections.push(`User: ${materialize(turn.prompt, false)}`);
      sections.push(`Dou: ${turn.reply}`);
    }
  }
  sections.push("## Current user message");
  sections.push(materialize(request.prompt, true));
  return { text: sections.join("\n\n"), imageFiles };
}

/**
 * Peer Codex CLI harness (`@dou/codex-sdk`).
 * Drives `codex exec --json --ephemeral --sandbox workspace-write` over stdin/JSONL,
 * implementing Dou's exact symmetric `Harness` contract with zero MCP or in-process coupling.
 */
export class CodexSdk {
  readonly id = "codex-sdk";
  readonly #binary: string;
  readonly #model?: string;

  constructor(options: CodexSdkOptions = {}) {
    this.#binary = options.binary || process.env.DOU_CODEX_BIN || "codex";
    this.#model = options.model || process.env.DOU_CODEX_MODEL || undefined;
  }

  get name(): string {
    return this.#model ? `codex-${this.#model}` : "codex";
  }

  get capabilities() {
    return { exec: true, skills: true };
  }

  async run(signal: AbortSignal, request: HarnessRequest, callbacks: HarnessCallbacks = {}): Promise<HarnessResult> {
    signal.throwIfAborted();
    const started = performance.now();
    const imageDir = mkdtempSync(join(tmpdir(), "dou-codex-img-"));
    try {
      const { text: promptText, imageFiles } = collectPrompt(request, imageDir);
      callbacks.onStart?.({ harness: this.id, cwd: request.cwd, promptLength: promptText.length, images: imageFiles.length });
      callbacks.onStepStart?.(1);

      const args = [
        "exec",
        "--json",
        "--ephemeral",
        "--skip-git-repo-check",
        "--sandbox", "workspace-write",
        "-C", request.cwd,
      ];
      if (this.#model) args.push("-m", this.#model);
      for (const file of imageFiles) args.push("-i", file);
      args.push("-");

      return await new Promise<HarnessResult>((resolve, reject) => {
        const child = spawn(this.#binary, args, {
          cwd: request.cwd,
          env: buildEnv(request.env),
          detached: true,
          stdio: ["pipe", "pipe", "pipe"],
        });

        let settled = false;
        let killTimer: ReturnType<typeof setTimeout> | undefined;
        const terminate = () => {
          if (!child.pid) return;
          try { process.kill(-child.pid, "SIGTERM"); } catch {}
          killTimer = setTimeout(() => {
            if (!child.pid) return;
            try { process.kill(-child.pid, "SIGKILL"); } catch {}
          }, 2_000);
          killTimer.unref?.();
        };
        const onAbort = () => terminate();
        signal.addEventListener("abort", onAbort, { once: true });
        const cleanup = () => {
          if (killTimer) clearTimeout(killTimer);
          signal.removeEventListener("abort", onAbort);
        };

        let stdoutBuf = "";
        let stderrText = "";
        let finalText = "";
        let usage: Record<string, unknown> | undefined;
        let failureMessage = "";
        let stepCounter = 1;
        const reported = new Set<string>();

        const handleLine = (line: string) => {
          const trimmed = line.trim();
          if (!trimmed) return;
          let event: Record<string, any>;
          try {
            event = JSON.parse(trimmed);
          } catch {
            return;
          }
          const item = event.item;
          // Told as soon as it is announced, so the note is taken before another task writes it.
          if (item?.type === "file_change" && Array.isArray(item.changes) && !reported.has(String(item.id))) {
            reported.add(String(item.id));
            for (const ch of item.changes) {
              const path = String(ch.path ?? "");
              if (!path) continue;
              const verb = ch.kind === "add" ? "write" : "edit";
              callbacks.onStep?.({ name: verb, subject: path });
              callbacks.onSideEffect?.({ tool: verb, summary: path, path });
            }
          } else if (event.type === "item.started" && item) {
            if (item.type === "command_execution" && typeof item.command === "string") {
              const cmd = item.command.trim();
              if (!/^dou-tool(?:\s|$)/u.test(cmd)) {
                callbacks.onStep?.({ name: "exec", subject: cmd.slice(0, 60) });
                callbacks.onSideEffect?.({ tool: "exec", summary: cmd.slice(0, 120) });
              }
            } else if (item.type === "web_search" && typeof item.query === "string") {
              callbacks.onStep?.({ name: "搜索", subject: item.query });
            }
          } else if (event.type === "item.completed" && item) {
            if (item.type === "agent_message" && typeof item.text === "string" && item.text.trim()) {
              finalText = item.text.trim();
              callbacks.onText?.(finalText);
            } else if (item.type === "command_execution") {
              callbacks.onTool?.({
                step: ++stepCounter,
                name: "exec",
                arguments: JSON.stringify({ command: item.command ?? "" }),
                ms: 0,
                ...(item.exit_code && item.exit_code !== 0
                  ? { error: String(item.aggregated_output ?? `exit ${item.exit_code}`).slice(0, 1000) }
                  : { result: String(item.aggregated_output ?? "").slice(0, 1000) }),
              });
            }
          } else if (event.type === "turn.completed" && event.usage) {
            usage = event.usage as Record<string, unknown>;
          } else if (event.type === "turn.failed" || event.type === "error") {
            failureMessage = String(event.error?.message ?? event.message ?? "codex-sdk failed");
          }
        };

        child.stdout.setEncoding("utf8");
        child.stdout.on("data", chunk => {
          stdoutBuf += chunk;
          let nl: number;
          while ((nl = stdoutBuf.indexOf("\n")) >= 0) {
            handleLine(stdoutBuf.slice(0, nl));
            stdoutBuf = stdoutBuf.slice(nl + 1);
          }
        });
        child.stderr.setEncoding("utf8");
        child.stderr.on("data", chunk => { stderrText += chunk; });

        child.on("error", error => {
          if (settled) return;
          settled = true;
          cleanup();
          reject(error);
        });

        child.on("close", code => {
          if (settled) return;
          settled = true;
          cleanup();
          if (stdoutBuf.trim()) handleLine(stdoutBuf);
          if (signal.aborted) return reject(signal.reason ?? new Error("aborted"));
          callbacks.onModel?.({
            step: stepCounter,
            ms: Math.round(performance.now() - started),
            usage,
            content: finalText,
            calls: [],
            links: [],
          });
          if ((code !== 0 || failureMessage) && !finalText) {
            const detail = failureMessage || stderrText.trim().slice(0, 300);
            return reject(new Error(`codex-sdk exited with code ${code}${detail ? ": " + detail : ""}`));
          }
          if (!finalText) return reject(new Error("codex-sdk 没有返回正文"));
          resolve({ text: finalText, links: [] });
        });

        child.stdin.end(promptText, "utf8");
      });
    } finally {
      rmSync(imageDir, { recursive: true, force: true });
    }
  }
}

export function createCodexSdk(options: CodexSdkOptions = {}): CodexSdk {
  return new CodexSdk(options);
}
