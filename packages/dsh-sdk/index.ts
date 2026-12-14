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

export type DshSdkOptions = {
  /** Path or binary name for DeepSeek Harness CLI (default `"dsh"`). */
  binary?: string;
  /** Headless profile name (default `"headless"`). */
  profile?: string;
  /** Permission preset passed via `--permission-mode` (default `"workspace-write"`). */
  mode?: string;
  /** Approval behavior passed via `--approval-policy` (default `"never"`). */
  approvalPolicy?: "ask" | "never";
  /** DeepSeek API key passed to dsh when not already set in environment. */
  apiKey?: string;
};

const secretEnvPattern = /^(?:DOU_|ASC_P8$|OPENAI_API_KEY$|ANTHROPIC_API_KEY$|GEMINI_API_KEY$|.*(?:_APP_SECRET|_PRIVATE_KEY)$)/iu;

function buildEnv(extra: Record<string, string>, apiKey?: string): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (v === undefined || secretEnvPattern.test(k)) continue;
    env[k] = v;
  }
  const userBins = [join(homedir(), ".local/bin"), "/opt/homebrew/bin", "/usr/local/bin"];
  const pathParts = [extra.PATH, ...userBins, env.PATH].filter((p): p is string => Boolean(p));
  env.PATH = pathParts.join(":");
  for (const [k, v] of Object.entries(extra)) {
    if (k !== "PATH") env[k] = v;
  }
  if (apiKey && !env.DEEPSEEK_API_KEY) env.DEEPSEEK_API_KEY = apiKey;
  return env;
}

function formatPrompt(request: HarnessRequest, imageDir: string): string {
  let imageNumber = 0;
  const materialize = (content: string | Part[]) => {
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
          out.push(`[Attached image: ${file}]`);
        }
      }
    }
    return out.join("\n");
  };

  const sections: string[] = ["## System instructions", request.system];
  if (request.history.length) {
    sections.push("## Conversation history");
    for (const turn of request.history) {
      sections.push(`User: ${materialize(turn.prompt)}`);
      sections.push(`Dou: ${turn.reply}`);
    }
  }
  sections.push("## Current task");
  sections.push(materialize(request.prompt));
  return sections.join("\n\n");
}

/**
 * Peer DeepSeek Harness (`@deepseek-ai/dsh`) subharness (`@dou/dsh-sdk`).
 * Drives `dsh --profile headless` over stdin/stdout with zero MCP dependency,
 * implementing Dou's symmetric `Harness` contract as a delegated subharness under leader `dou-sdk`.
 */
export class DshSdk {
  readonly id = "dsh-sdk";
  readonly #binary: string;
  readonly #profile: string;
  readonly #mode: string;
  readonly #approvalPolicy: "ask" | "never";
  readonly #apiKey?: string;

  constructor(options: DshSdkOptions = {}) {
    this.#binary = options.binary || process.env.DOU_DSH_BIN || "dsh";
    this.#profile = options.profile || process.env.DOU_DSH_PROFILE || "headless";
    this.#mode = options.mode || process.env.DOU_DSH_MODE || "workspace-write";
    this.#approvalPolicy = options.approvalPolicy || (process.env.DOU_DSH_APPROVAL_POLICY === "ask" ? "ask" : "never");
    this.#apiKey = options.apiKey || process.env.DEEPSEEK_API_KEY || process.env.DOU_API_KEY || undefined;
  }

  get name(): string {
    return "dsh";
  }

  get capabilities() {
    return { exec: true, skills: true };
  }

  async run(signal: AbortSignal, request: HarnessRequest, callbacks: HarnessCallbacks = {}): Promise<HarnessResult> {
    signal.throwIfAborted();
    const started = performance.now();
    const imageDir = mkdtempSync(join(tmpdir(), "dou-dsh-img-"));
    try {
      const promptText = formatPrompt(request, imageDir);
      callbacks.onStart?.({ harness: this.id, cwd: request.cwd, promptLength: promptText.length });
      callbacks.onStepStart?.(1);

      const args = ["--profile", this.#profile, "--permission-mode", this.#mode, "--approval-policy", this.#approvalPolicy, "-"];

      return await new Promise<HarnessResult>((resolve, reject) => {
        const child = spawn(this.#binary, args, {
          cwd: request.cwd,
          env: buildEnv(request.env, this.#apiKey),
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

        let stdoutText = "";
        let stderrText = "";

        child.stdout.setEncoding("utf8");
        child.stdout.on("data", chunk => {
          stdoutText += chunk;
          callbacks.onText?.(chunk);
        });
        child.stderr.setEncoding("utf8");
        child.stderr.on("data", chunk => { stderrText += chunk; });

        child.on("error", error => {
          if (settled) return;
          settled = true;
          cleanup();
          const code = (error as NodeJS.ErrnoException).code;
          if (code === "ENOENT") {
            return reject(new Error(`dsh-sdk 未安装（找不到 ${this.#binary}，可在主 Mac 安装 @deepseek-ai/dsh）`));
          }
          reject(error);
        });

        child.on("close", code => {
          if (settled) return;
          settled = true;
          cleanup();
          if (signal.aborted) return reject(signal.reason ?? new Error("aborted"));
          const finalText = stdoutText.trim();
          callbacks.onModel?.({
            step: 1,
            ms: Math.round(performance.now() - started),
            content: finalText,
            calls: [],
            links: [],
          });
          if (code !== 0 && !finalText) {
            const detail = stderrText.trim().slice(0, 300);
            return reject(new Error(`dsh-sdk exited with code ${code}${detail ? ": " + detail : ""}`));
          }
          if (!finalText) return reject(new Error("dsh-sdk 没有返回正文"));
          resolve({ text: finalText, links: [] });
        });

        child.stdin.end(promptText, "utf8");
      });
    } finally {
      rmSync(imageDir, { recursive: true, force: true });
    }
  }
}

export function createDshSdk(options: DshSdkOptions = {}): DshSdk {
  return new DshSdk(options);
}
