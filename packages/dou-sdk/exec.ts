import { spawn } from "node:child_process";
import { tool } from "./types.ts";
import type { ExecClassification, ExecMode, ExecResult, Tool } from "./types.ts";

const defaultTimeoutMs = 60_000;
const maxTimeoutMs = 300_000;
const maxStreamBytes = 32 << 10;

// Patterns that are unconditionally blocked regardless of ExecMode:
// privilege escalation, destructive system/home wipes, remote pipe-to-shell, and reading Dou's own secret config files.
const hardBlockedPatterns: { pattern: RegExp; reason: string }[] = [
  { pattern: /(?:^|[;&|(\s])sudo(?:\s|$)/u, reason: "privilege escalation (sudo) is not permitted" },
  { pattern: /\brm\s+-[^\n;|&]*r[^\n;|&]*f[^\n;|&]*\s+(?:\/|~|\$HOME)(?:\/?\s|$|["'])/u, reason: "destructive recursive delete on root or home is blocked" },
  { pattern: /\brm\s+-[^\n;|&]*f[^\n;|&]*r[^\n;|&]*\s+(?:\/|~|\$HOME)(?:\/?\s|$|["'])/u, reason: "destructive recursive delete on root or home is blocked" },
  { pattern: /\b(?:mkfs|diskutil\s+erase|shutdown|reboot|halt|poweroff)\b/u, reason: "system-level destructive command is blocked" },
  { pattern: /\b(?:curl|wget)\b[^\n|]*\|\s*(?:sh|bash|zsh)\b/u, reason: "piping remote content directly into a shell is blocked" },
  { pattern: /\.config\/dou\b|\.local\/state\/dou\b/u, reason: "reading Dou's private config or state files via exec is blocked" },
  { pattern: /\/\.ssh\/id_|\/\.aws\/credentials\b/u, reason: "accessing SSH private keys or cloud credentials is blocked" },
];

// A sweep of the whole home folder reaches Music, Photos and Desktop, and macOS answers with a permission prompt on the
// primary Mac (2026-11-26: `find ~ -maxdepth 3` asked for Apple Music access). Checked outside quotes, so a search phrase may say it.
const homeSweep = /\b(?:find|fd|tree|du|rg|ls\s+-\S*R\S*|grep\s+-\S*[rR]\S*)\b[^\n;&|]*?\s(?:~|\$HOME|\/Users\/[^/\s]+)\/?(?=\s|$)/u;

// Clearly read-only single commands / subcommands (must contain no redirection, subshell mutation, or chaining with writes).
const readOnlyPrefixes = [
  /^cd(?:\s+[^;&|]+)?$/u,
  /^(?:ls|ll|pwd|whoami|uname|date|which|command\s+-v|type|echo|printf|cat|head|tail|wc|file|stat|du|df|env|printenv)\b/u,
  /^(?:\/usr\/bin\/)?textutil\s+-convert\s+txt\s+-stdout\b/u,
  /^(?:rg|grep|egrep|fgrep|find|fd|tree|jq|yq|sort|uniq|cut|tr|awk|sed\s+-n)\b/u,
  /^git\s+(?:status|log|diff|show|branch(?:\s+--list|\s+-a|\s+-v)?|rev-parse|describe|tag(?:\s+-l)?|remote\s+-v)\b/u,
  /^dou-tool\s+(?:cite|recall|schedule|digest|review|--help|-h)\b/u,
  // Asking the user, or telling them something, changes nothing a second run could repeat.
  /^dou-tool\s+(?:ask|say)\b/u,
  /^dou-tool\s+mail\s+watch\s+--mode(?:=|\s+)list$/u,
  /^dou-tool\s+[a-z][a-z0-9-]*\s+(?:accounts|drafts|list|search|read|get|status|show|info|fetch|check|help|--help|-h)\b/u,
  /^lark-cli\s+(?:--version|-v|--help|-h|help|schema|config\s+(?:show|list|get)|auth\s+status)\b/u,
  /^lark-cli\s+[a-z-]+\s+\+?[a-z-]*(?:list|get|search|read|show|info|fetch|query|check|export|view|agenda|status)\b/u,
  /^lark-cli\s+[a-z-]+\s+.*(?:--help|-h|--dry-run)\b/u,
  /^gh\s+(?:status|pr\s+(?:list|view|status|checks|diff)|issue\s+(?:list|view|status)|repo\s+view|run\s+(?:list|view))\b/u,
  /^(?:node|python3?|swift|rustc|cargo|go|npm|pnpm|bun)\s+(?:--version|-v|-V)\s*$/u,
];

const shellWriteOperators = /(?:>>?|\btee\b|\bchmod\b|\bchown\b|\brm\b|\bmv\b|\bcp\b|\bmkdir\b|\btouch\b|\bln\b|\bkill\b|\bpkill\b)/u;

const harmlessRedirects = /(?:^|\s)(?:2>&1|1>&2|2>\s*\/dev\/null)(?=\s|$|[;&|])/gu;

// Splits a shell command on unquoted `&&`, `||`, `|`, `;` so quoted Markdown tables (`| col |`) or text stay intact.
export function splitShellSegments(command: string): string[] {
  const segments: string[] = [];
  let current = "";
  let quote: "'" | '"' | null = null;
  let escaped = false;
  for (let i = 0; i < command.length; i++) {
    const ch = command[i]!;
    if (escaped) { current += ch; escaped = false; continue; }
    if (quote === "'") {
      current += ch;
      if (ch === "'") quote = null;
      continue;
    }
    if (quote === '"') {
      current += ch;
      if (ch === "\\") escaped = true;
      else if (ch === '"') quote = null;
      continue;
    }
    if (ch === "\\") { current += ch; escaped = true; continue; }
    if (ch === "'" || ch === '"') { quote = ch; current += ch; continue; }
    const next = command[i + 1];
    if ((ch === "&" && next === "&") || (ch === "|" && next === "|")) {
      if (current.trim()) segments.push(current.trim());
      current = "";
      i++;
      continue;
    }
    if (ch === "|" || ch === ";") {
      if (current.trim()) segments.push(current.trim());
      current = "";
      continue;
    }
    current += ch;
  }
  if (current.trim()) segments.push(current.trim());
  return segments;
}

// Replaces quoted string bodies with empty quotes so shell-operator checks inspect only shell syntax, not literal quote arguments.
function stripQuotedText(command: string): string {
  let out = "";
  let quote: "'" | '"' | null = null;
  let escaped = false;
  for (let i = 0; i < command.length; i++) {
    const ch = command[i]!;
    if (escaped) { escaped = false; continue; }
    if (quote === "'") {
      if (ch === "'") { quote = null; out += "'"; }
      continue;
    }
    if (quote === '"') {
      if (ch === "\\") { escaped = true; continue; }
      if (ch === '"') { quote = null; out += '"'; continue; }
      // Keep unescaped command substitution `$(` / `` ` `` inside double quotes visible to safety checks.
      if (ch === "`") out += ch;
      else if (ch === "$" && command[i + 1] === "(") { out += "$("; i++; }
      continue;
    }
    if (ch === "\\") { escaped = true; continue; }
    if (ch === "'" || ch === '"') { quote = ch; out += ch; continue; }
    out += ch;
  }
  return out;
}

/** Classifies a shell command into `blocked`, `readonly`, or `mutating`. */
export function classifyCommand(command: string): ExecClassification {
  const trimmed = command.trim();
  if (!trimmed) return { kind: "blocked", reason: "empty command" };
  for (const { pattern, reason } of hardBlockedPatterns) {
    if (pattern.test(trimmed)) return { kind: "blocked", reason };
  }
  const syntaxOnly = stripQuotedText(trimmed).replace(harmlessRedirects, " ").trim();
  if (homeSweep.test(syntaxOnly)) {
    return { kind: "blocked", reason: "searching the whole home folder reaches macOS-protected folders and pops a permission prompt; search a specific folder" };
  }
  if (shellWriteOperators.test(syntaxOnly) || /\$\(|`/u.test(syntaxOnly)) return { kind: "mutating" };
  // Split pipelines / `&&` segments outside quotes and consider readonly only if every segment matches a known read-only prefix.
  const segments = splitShellSegments(trimmed).map(seg => seg.replace(harmlessRedirects, " ").trim()).filter(Boolean);
  if (segments.length > 0 && segments.every(seg => readOnlyPrefixes.some(re => re.test(seg)))) {
    return { kind: "readonly" };
  }
  return { kind: "mutating" };
}

// Removes provider/Feishu/relay/signing credentials from inherited process environments.
const secretEnvPattern = /^(?:DOU_|ASC_P8$|OPENAI_API_KEY$|ANTHROPIC_API_KEY$|DEEPSEEK_API_KEY$|GEMINI_API_KEY$|.*(?:_API_KEY|_APP_SECRET|_PRIVATE_KEY)$)/iu;

export function sanitizedEnv(base: NodeJS.ProcessEnv = process.env, extra: Record<string, string> = {}): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {};
  for (const [key, value] of Object.entries(base)) {
    if (value === undefined) continue;
    if (secretEnvPattern.test(key)) continue;
    env[key] = value;
  }
  for (const [key, value] of Object.entries(extra)) {
    if (key === "PATH" && env.PATH) env.PATH = `${value}:${env.PATH}`;
    else env[key] = value;
  }
  return env;
}

function capOutput(chunks: Buffer[], totalBytes: number): { text: string; truncated: boolean } {
  const combined = Buffer.concat(chunks);
  if (totalBytes <= maxStreamBytes) return { text: combined.toString("utf8"), truncated: false };
  const headSize = Math.floor(maxStreamBytes * 0.45);
  const tailSize = maxStreamBytes - headSize;
  const head = combined.subarray(0, headSize).toString("utf8");
  const tail = combined.subarray(Math.max(0, combined.length - tailSize)).toString("utf8");
  return {
    text: `${head}\n…（中间省略 ${totalBytes - maxStreamBytes} 字节）…\n${tail}`,
    truncated: true,
  };
}

export type RunExecOptions = {
  command: string;
  cwd: string;
  timeoutMs?: number;
  signal?: AbortSignal;
  env?: NodeJS.ProcessEnv;
  extraEnv?: Record<string, string>;
  shell?: string;
};

/**
 * Runs a shell command in its own process group so timeouts and aborts terminate the entire subtree cleanly,
 * with sanitized environment variables (plus explicit task-scoped `extraEnv`) and bounded stdout/stderr capture.
 */
export function runExec(options: RunExecOptions): Promise<ExecResult> {
  const timeoutMs = Math.min(Math.max(options.timeoutMs ?? defaultTimeoutMs, 1_000), maxTimeoutMs);
  const shell = options.shell || (process.platform === "darwin" ? "/bin/zsh" : "/bin/sh");
  const started = performance.now();

  return new Promise<ExecResult>((resolve, reject) => {
    if (options.signal?.aborted) return reject(options.signal.reason ?? new Error("aborted"));

    // As sh and bash do: zsh drops the whole command when `--include=*.md` matches no file or `echo ===` names no program, and
    // still exits 0 (30 commands in the 14 days to 2026-12-25 ended there, and read as a search that found nothing).
    const asSh = shell.endsWith("zsh") ? ["-o", "NO_NOMATCH", "-o", "NO_EQUALS"] : [];
    const child = spawn(shell, [...asSh, "-lc", options.command], {
      cwd: options.cwd,
      env: options.env ?? sanitizedEnv(process.env, options.extraEnv),
      detached: true,
      stdio: ["ignore", "pipe", "pipe"],
    });

    const stdoutChunks: Buffer[] = [];
    const stderrChunks: Buffer[] = [];
    let stdoutBytes = 0;
    let stderrBytes = 0;
    const hardCaptureCap = maxStreamBytes * 4;

    const collect = (target: Buffer[], chunk: Buffer, current: number) => {
      const next = current + chunk.length;
      if (current < hardCaptureCap) {
        target.push(chunk);
      } else if (target.length > 2) {
        target.splice(1, 1);
        target.push(chunk);
      }
      return next;
    };

    child.stdout.on("data", (chunk: Buffer) => { stdoutBytes = collect(stdoutChunks, chunk, stdoutBytes); });
    child.stderr.on("data", (chunk: Buffer) => { stderrBytes = collect(stderrChunks, chunk, stderrBytes); });

    let timedOut = false;
    let settled = false;
    let exited: { code: number | null; sig: NodeJS.Signals | null } | undefined;
    let killEscalation: ReturnType<typeof setTimeout> | undefined;
    let orphanTimer: ReturnType<typeof setTimeout> | undefined;
    let forceCloseTimer: ReturnType<typeof setTimeout> | undefined;

    const terminateGroup = () => {
      if (!child.pid) return;
      try { process.kill(-child.pid, "SIGTERM"); } catch {}
      killEscalation = setTimeout(() => {
        if (!child.pid) return;
        try { process.kill(-child.pid, "SIGKILL"); } catch {}
      }, 2_000);
      killEscalation.unref?.();
    };

    const timer = setTimeout(() => {
      timedOut = true;
      terminateGroup();
    }, timeoutMs);

    const onAbort = () => terminateGroup();
    options.signal?.addEventListener("abort", onAbort, { once: true });

    const cleanup = () => {
      clearTimeout(timer);
      if (killEscalation) clearTimeout(killEscalation);
      if (orphanTimer) clearTimeout(orphanTimer);
      if (forceCloseTimer) clearTimeout(forceCloseTimer);
      options.signal?.removeEventListener("abort", onAbort);
    };

    const finish = (exitCode: number | null, sig: NodeJS.Signals | null) => {
      if (settled) return;
      settled = true;
      cleanup();
      if (options.signal?.aborted) return reject(options.signal.reason ?? new Error("aborted"));
      const out = capOutput(stdoutChunks, stdoutBytes);
      const err = capOutput(stderrChunks, stderrBytes);
      resolve({
        exitCode,
        signal: sig,
        stdout: out.text,
        stderr: err.text,
        timedOut,
        truncated: out.truncated || err.truncated,
        ms: Math.round(performance.now() - started),
      });
    };

    child.on("error", error => {
      if (settled) return;
      settled = true;
      cleanup();
      reject(error);
    });

    // If the shell itself has already exited but a background child kept stdout/stderr open, reap the group
    // promptly instead of hanging until timeoutMs (e.g. `dns-sd ... & sleep 4` hanging 60 s).
    child.on("exit", (code, sig) => {
      exited = { code, sig };
      if (settled || timedOut || options.signal?.aborted) return;
      orphanTimer = setTimeout(() => {
        if (settled) return;
        terminateGroup();
        forceCloseTimer = setTimeout(() => {
          child.stdout.destroy();
          child.stderr.destroy();
          finish(exited!.code, exited!.sig);
        }, 500);
        forceCloseTimer.unref?.();
      }, 500);
      orphanTimer.unref?.();
    });

    child.on("close", (exitCode, sig) => finish(exitCode, sig));
  });
}

export const execToolDefinition: Tool = tool(
  "exec",
  "Run a local CLI or shell command (such as dou-tool, lark-cli, gh, or read-only inspection commands). " +
  "Use the dedicated read/locate/grep/write/edit tools for workspace files instead of shell redirection.",
  ["command", "purpose"],
  {
    command: { type: "string", description: "Shell command to run" },
    purpose: { type: "string", description: "Short human-readable summary of what this command does, in the user's language" },
    timeout_ms: { type: "integer", minimum: 1000, maximum: maxTimeoutMs, description: "Optional timeout in milliseconds (default 60000)" },
  },
);

export function parseExecMode(raw?: string): ExecMode {
  const value = (raw ?? "").trim().toLowerCase();
  if (value === "off" || value === "0" || value === "false") return "off";
  if (value === "readonly" || value === "read-only" || value === "ro") return "readonly";
  return "auto";
}
