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

export type ClaudeSdkOptions = {
  /** Path or binary name for Claude Code CLI (default `"claude"`). */
  binary?: string;
  /** Optional model alias or id (e.g. `"sonnet"`, `"opus"`). */
  model?: string;
  /** Permission mode passed to `claude -p` (default `"bypassPermissions"`). */
  permissionMode?: string;
};

const secretEnvPattern = /^(?:DOU_|ASC_P8$|DEEPSEEK_API_KEY$|OPENAI_API_KEY$|GEMINI_API_KEY$|.*(?:_APP_SECRET|_PRIVATE_KEY)$)/iu;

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

function materializeContent(content: string | Part[], imageDir: string, counter: { n: number }): string {
  if (typeof content === "string") return content;
  const parts: string[] = [];
  for (const part of content) {
    if (part.type === "text") {
      parts.push(part.text);
    } else if (part.type === "image_url") {
      const match = /^data:image\/([a-z0-9+.-]+);base64,(.+)$/iu.exec(part.image_url.url);
      if (match) {
        const ext = match[1] === "jpeg" ? "jpg" : match[1]!;
        const file = join(imageDir, `image-${++counter.n}.${ext}`);
        writeFileSync(file, Buffer.from(match[2]!, "base64"));
        parts.push(`[Attached image saved at: ${file}]`);
      }
    }
  }
  return parts.join("\n");
}

function formatPrompt(request: HarnessRequest, imageDir: string): string {
  const counter = { n: 0 };
  const sections: string[] = [];
  if (request.history.length) {
    sections.push("## Conversation history");
    for (const turn of request.history) {
      sections.push(`User: ${materializeContent(turn.prompt, imageDir, counter)}`);
      sections.push(`Dou: ${turn.reply}`);
    }
  }
  sections.push("## Current user message");
  sections.push(materializeContent(request.prompt, imageDir, counter));
  return sections.join("\n\n");
}

function mapToolStep(name: string, input: Record<string, unknown>): { step?: Step; sideEffect?: { tool: string; summary: string; path?: string } } {
  const lower = name.toLowerCase();
  if (lower === "bash") {
    const cmd = typeof input.command === "string" ? input.command.trim() : "";
    if (/^dou-tool(?:\s|$)/u.test(cmd)) return {};
    const desc = typeof input.description === "string" && input.description.trim() ? input.description.trim() : cmd.slice(0, 60);
    return {
      step: { name: "exec", subject: desc },
      sideEffect: { tool: "exec", summary: `${desc}: ${cmd.slice(0, 120)}` },
    };
  }
  if (lower === "read") return { step: { name: "read", subject: String(input.file_path ?? input.path ?? "") } };
  if (lower === "grep") return { step: { name: "grep", subject: String(input.pattern ?? "") } };
  if (lower === "glob") return { step: { name: "locate", subject: String(input.pattern ?? "") } };
  if (lower === "write" || lower === "edit" || lower === "multiedit") {
    const path = String(input.file_path ?? input.path ?? "");
    const verb = lower === "write" ? "write" : "edit";
    return { step: { name: verb, subject: path }, sideEffect: { tool: verb, summary: path, path } };
  }
  if (lower === "websearch") return { step: { name: "搜索", subject: String(input.query ?? "") } };
  if (lower === "webfetch") return { step: { name: "打开", subject: String(input.url ?? "") } };
  return { step: { name: lower, subject: JSON.stringify(input).slice(0, 60) } };
}

/**
 * Peer Claude Code harness (`@dou/claude-sdk`).
 * Drives the local `claude` CLI in NDJSON print mode (`--output-format stream-json`),
 * implementing Dou's exact symmetric `Harness` contract with zero MCP or in-process coupling.
 */
export class ClaudeSdk {
  readonly id = "claude-sdk";
  readonly #binary: string;
  readonly #model?: string;
  readonly #permissionMode: string;

  constructor(options: ClaudeSdkOptions = {}) {
    this.#binary = options.binary || process.env.DOU_CLAUDE_BIN || "claude";
    this.#model = options.model || process.env.DOU_CLAUDE_MODEL || undefined;
    this.#permissionMode = options.permissionMode || "bypassPermissions";
  }

  get name(): string {
    return this.#model ? `claude-${this.#model}` : "claude-code";
  }

  get capabilities() {
    return { exec: true, skills: true };
  }

  async run(signal: AbortSignal, request: HarnessRequest, callbacks: HarnessCallbacks = {}): Promise<HarnessResult> {
    signal.throwIfAborted();
    const started = performance.now();
    const imageDir = mkdtempSync(join(tmpdir(), "dou-claude-img-"));
    try {
      const promptText = formatPrompt(request, imageDir);
      callbacks.onStart?.({ harness: this.id, cwd: request.cwd, promptLength: promptText.length });
      callbacks.onStepStart?.(1);

      const args = [
        "-p",
        "--output-format", "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--no-session-persistence",
        "--permission-mode", this.#permissionMode,
        "--append-system-prompt", request.system,
      ];
      if (this.#model) args.push("--model", this.#model);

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
        let streamedText = "";
        let finalResultText = "";
        let finalUsage: Record<string, unknown> | undefined;
        let stepCounter = 1;
        const seenToolIds = new Set<string>();

        const handleLine = (line: string) => {
          const trimmed = line.trim();
          if (!trimmed) return;
          let event: Record<string, any>;
          try {
            event = JSON.parse(trimmed);
          } catch {
            return;
          }
          if (event.type === "stream_event") {
            const delta = event.event?.delta;
            if (delta?.type === "text_delta" && typeof delta.text === "string" && delta.text) {
              streamedText += delta.text;
              callbacks.onText?.(delta.text);
            }
          } else if (event.type === "assistant" && Array.isArray(event.message?.content)) {
            for (const block of event.message.content) {
              if (block?.type === "tool_use" && typeof block.name === "string") {
                const id = String(block.id ?? `${block.name}-${seenToolIds.size}`);
                if (seenToolIds.has(id)) continue;
                seenToolIds.add(id);
                const input = block.input && typeof block.input === "object" ? block.input as Record<string, unknown> : {};
                const mapped = mapToolStep(block.name, input);
                if (mapped.sideEffect) callbacks.onSideEffect?.(mapped.sideEffect);
                if (mapped.step) callbacks.onStep?.(mapped.step);
                callbacks.onTool?.({
                  step: ++stepCounter,
                  name: block.name,
                  arguments: JSON.stringify(input),
                  ms: 0,
                  result: "(streamed)",
                });
              }
            }
          } else if (event.type === "result") {
            if (typeof event.result === "string") finalResultText = event.result;
            if (event.usage && typeof event.usage === "object") finalUsage = event.usage as Record<string, unknown>;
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
          const text = (finalResultText || streamedText).trim();
          callbacks.onModel?.({
            step: stepCounter,
            ms: Math.round(performance.now() - started),
            usage: finalUsage,
            content: text,
            calls: [],
            links: [],
          });
          if (code !== 0 && !text) {
            return reject(new Error(`claude-sdk exited with code ${code}${stderrText.trim() ? ": " + stderrText.trim().slice(0, 300) : ""}`));
          }
          if (!text) return reject(new Error("claude-sdk 没有返回正文"));
          resolve({ text, links: [] });
        });

        child.stdin.end(promptText, "utf8");
      });
    } finally {
      rmSync(imageDir, { recursive: true, force: true });
    }
  }
}

export function createClaudeSdk(options: ClaudeSdkOptions = {}): ClaudeSdk {
  return new ClaudeSdk(options);
}
