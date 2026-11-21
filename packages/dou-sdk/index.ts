import { parseExecMode } from "./exec.ts";
import { runLoop } from "./loop.ts";
import { Model } from "./model.ts";
import { discoverSkills } from "./skills.ts";
import type { ExecMode, HarnessCapabilities, SdkCallbacks, SdkRequest, SdkResult, SkillMeta } from "./types.ts";

export { classifyCommand, execToolDefinition, parseExecMode, runExec, sanitizedEnv } from "./exec.ts";
export { runLoop } from "./loop.ts";
export { Model } from "./model.ts";
export { discoverSkills, formatSkillsPrompt, loadSkillFile, parseFrontmatter, skillToolDefinition } from "./skills.ts";
export { errorMessage, tool } from "./types.ts";
export type {
  ApprovalDecision,
  ApprovalRequest,
  ExecClassification,
  ExecMode,
  ExecResult,
  HarnessCapabilities,
  Link,
  Message,
  Part,
  SdkCallbacks,
  SdkRequest,
  SdkResult,
  SdkToolCall,
  SdkToolResult,
  SdkTurn,
  SideEffect,
  SkillMeta,
  Step,
  Tool,
  ToolCall,
} from "./types.ts";

export type DouSdkOptions = {
  baseUrl?: string;
  model?: string;
  apiKey?: string;
  /** Working directory for `exec` commands. Required to enable `exec`. */
  cwd?: string;
  /** Execution policy for built-in `exec`: `"off"` | `"readonly"` | `"auto"` (default `"off"` unless `cwd` is given). */
  execMode?: ExecMode;
  /** Directories scanned for `SKILL.md` skills (later directories override earlier ones on name collision). */
  skillDirs?: readonly string[];
  /** When true, mutating `exec` commands refuse unless an `onApproval` callback explicitly approves them. */
  requireApprovalForWrites?: boolean;
};

/**
 * First-party lightweight execution harness (`dou-sdk`).
 * Equal peer to external harnesses (`claude-sdk`, `codex-sdk`) behind Dou's `Harness` protocol,
 * providing OpenAI/DeepSeek streaming, multi-step tool loop, `SKILL.md` discovery, and policy-checked `exec`.
 */
export class DouSdk {
  readonly id = "dou-sdk";
  readonly #model: Model;
  readonly #cwd?: string;
  readonly #execMode: ExecMode;
  readonly #skillDirs: readonly string[];
  readonly #requireApprovalForWrites: boolean;

  constructor(options: DouSdkOptions = {}) {
    this.#model = new Model(options.baseUrl, options.model, options.apiKey);
    this.#cwd = options.cwd;
    this.#execMode = options.execMode ?? (options.cwd ? parseExecMode(process.env.DOU_EXEC) : "off");
    this.#skillDirs = options.skillDirs ?? [];
    this.#requireApprovalForWrites = options.requireApprovalForWrites ?? false;
  }

  get name(): string {
    return this.#model.name;
  }

  get capabilities(): HarnessCapabilities {
    return {
      exec: this.#execMode !== "off" && Boolean(this.#cwd),
      skills: this.#skillDirs.length > 0,
    };
  }

  /** Discovers available skills fresh from disk so newly installed skills work without restarting. */
  listSkills(): SkillMeta[] {
    return discoverSkills(this.#skillDirs);
  }

  run(signal: AbortSignal, request: SdkRequest, callbacks?: SdkCallbacks): Promise<SdkResult> {
    const skills = this.listSkills();
    return runLoop(this.#model, signal, request, callbacks, {
      cwd: this.#cwd,
      execMode: this.#execMode,
      skills,
      requireApprovalForWrites: this.#requireApprovalForWrites,
    });
  }
}

export function createDouSdk(options: DouSdkOptions = {}): DouSdk {
  return new DouSdk(options);
}
