import { parseExecMode } from "./exec.ts";
import { runLoop } from "./loop.ts";
import { Model } from "./model.ts";
import { discoverSkills } from "./skills.ts";
import type { ExecMode, HarnessCapabilities, SdkCallbacks, SdkRequest, SdkResult, SkillMeta } from "./types.ts";

export { classifyCommand, execToolDefinition, parseExecMode, runExec, sanitizedEnv } from "./exec.ts";
export { executeFsTool, fsToolDefinitions, isFsTool } from "./fs.ts";
export { runLoop } from "./loop.ts";
export { Model } from "./model.ts";
export { discoverSkills, formatSkillsPrompt, loadSkillFile, parseFrontmatter, skillToolDefinition } from "./skills.ts";
export { errorMessage, Failure, tool } from "./types.ts";
export type {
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
  /** Execution policy for built-in `exec`: `"off"` | `"readonly"` | `"auto"` (default from `DOU_EXEC` or `"auto"`). */
  execMode?: ExecMode;
  /** Directories scanned for `SKILL.md` skills (later directories override earlier ones on name collision). */
  skillDirs?: readonly string[];
  /** Lowercase basenames protected from `write`/`edit` (e.g. `["agents.md", "claude.md"]`). */
  protectedFiles?: readonly string[];
};

/**
 * First-party standalone lightweight Agent SDK (`@dou/sdk`).
 * Equal peer to external harnesses (`claude-sdk`, `codex-sdk`) behind Dou's symmetric `Harness` protocol:
 * owns its own model loop, workspace file tools, `SKILL.md` discovery, and policy-checked `exec`.
 */
export class DouSdk {
  readonly id = "dou-sdk";
  readonly #model: Model;
  readonly #execMode: ExecMode;
  readonly #skillDirs: readonly string[];
  readonly #protectedFiles: readonly string[];

  constructor(options: DouSdkOptions = {}) {
    this.#model = new Model(options.baseUrl, options.model, options.apiKey);
    this.#execMode = options.execMode ?? parseExecMode(process.env.DOU_EXEC);
    this.#skillDirs = options.skillDirs ?? [];
    this.#protectedFiles = options.protectedFiles ?? [];
  }

  get name(): string {
    return this.#model.name;
  }

  get capabilities(): HarnessCapabilities {
    return {
      reportsWorkspaceWrites: true,
      exec: this.#execMode !== "off",
      skills: this.#skillDirs.length > 0,
    };
  }

  /** Discovers available skills fresh from disk so newly installed skills work without restarting. */
  listSkills(): SkillMeta[] {
    return discoverSkills(this.#skillDirs);
  }

  /** One question to the model: no tools, no conversation, no workspace. */
  async ask(signal: AbortSignal, system: string, question: string): Promise<{ text: string; usage?: Record<string, unknown> }> {
    const { content, usage } = await this.#model.complete(signal, [{ role: "system", content: system }, { role: "user", content: question }], [], undefined, 16_384);
    return { text: content.trim(), usage };
  }

  run(signal: AbortSignal, request: SdkRequest, callbacks?: SdkCallbacks): Promise<SdkResult> {
    const skills = this.listSkills();
    return runLoop(this.#model, signal, request, callbacks, {
      execMode: this.#execMode,
      skills,
      skillDirs: this.#skillDirs,
      protectedFiles: this.#protectedFiles,
    });
  }
}

export function createDouSdk(options: DouSdkOptions = {}): DouSdk {
  return new DouSdk(options);
}
