// Pure, symmetric execution harness protocol (docs/harness.md).
// Every SDK (`packages/dou-sdk`, `claude-sdk`, `codex-sdk`) implements the exact same `Harness` interface:
// Dou Core never passes in-process JS tool callbacks; Dou-specific capabilities (`cite`, `recall`, `ask`, `keep`, …)
// are reached uniformly by every SDK via `bin/dou-tool` over the task's private local bridge socket.

// A user message with images is a list of parts; providers take images as data: URLs.
export type Part = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };

// A web page the answer cites.
export type Link = { url: string; title: string };

// One activity step shown in the conversation timeline.
export type Step = { name: string; subject: string };

export function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

export type SideEffect = {
  tool: string;
  summary: string;
  /** Workspace-relative path when the side effect touches a workspace file. */
  path?: string;
};

export type HarnessCapabilities = {
  exec: boolean;
  skills: boolean;
  /** Reports named file writes and brackets each shell execution with beforeCommand. */
  reportsWorkspaceWrites?: boolean;
};

export type HarnessTurn = {
  prompt: string | Part[];
  reply: string;
};

export type HarnessRequest = {
  system: string;
  history: HarnessTurn[];
  prompt: string | Part[];
  /** Working directory for the turn (typically ~/AI). */
  cwd: string;
  /** Task-scoped environment injected into child CLI executions (bridge socket, ephemeral token, PATH). */
  env: Record<string, string>;
  /** Confines this turn: the only commands it may run. It has no web either. */
  confined?: RegExp;
};

export type HarnessModelEvent = {
  step: number;
  ms: number;
  usage?: Record<string, unknown>;
  content: string;
  reasoning?: string;
  calls: unknown[];
  links: Link[];
};

export type HarnessToolEvent = {
  step: number;
  name: string;
  arguments: string;
  ms: number;
  result?: string;
  error?: string;
};

export type HarnessCallbacks = {
  onStart?: (messages: unknown) => void;
  onStepStart?: (step: number) => void;
  onText?: (delta: string) => void;
  onStep?: (step: Step) => void;
  // The model service cannot be reached and the run waits for it, with the reason in the user's words; no reason once it is back.
  onWaiting?: (reason?: string) => void;
  onLink?: (link: Link) => void;
  onModel?: (event: HarnessModelEvent) => void;
  onTool?: (event: HarnessToolEvent) => void;
  beforeCommand?: () => Promise<() => Promise<void>>;
  /** Called with a file's new content before it is saved; throwing refuses the write. */
  beforeFileWrite?: (path: string, content: string) => Promise<void>;
  onSideEffect?: (effect: SideEffect) => void;
  /** Called with what would be the final answer. A returned note is said to the model as the program's, and the turn goes on. */
  onFinish?: (text: string) => string | undefined;
};

export type HarnessResult = {
  text: string;
  links: Link[];
};

export interface Harness {
  /** Stable identifier for this harness, e.g. "dou-sdk", "claude-sdk", "codex-sdk". */
  readonly id: string;
  /** Display name of the underlying model/runtime shown to clients, e.g. "deepseek-flash". */
  readonly name: string;
  /** Runtime capabilities advertised by this harness. */
  readonly capabilities?: HarnessCapabilities;
  /** Runs one conversation turn to completion, streaming progress through callbacks. */
  run(signal: AbortSignal, request: HarnessRequest, callbacks?: HarnessCallbacks): Promise<HarnessResult>;
  /** One question to the model with no tools and no conversation, for a harness that can. */
  ask?(signal: AbortSignal, system: string, question: string): Promise<{ text: string; usage?: Record<string, unknown> }>;
}

// Registry of equal peer harnesses configured for a Dou service.
export class HarnessRegistry {
  readonly #harnesses = new Map<string, Harness>();
  #defaultId: string;

  constructor(initial: Harness) {
    this.#harnesses.set(initial.id, initial);
    this.#defaultId = initial.id;
  }

  register(harness: Harness, makeDefault = false) {
    this.#harnesses.set(harness.id, harness);
    if (makeDefault) this.#defaultId = harness.id;
    return this;
  }

  get default(): Harness {
    return this.#harnesses.get(this.#defaultId)!;
  }

  get(id?: string): Harness {
    if (!id) return this.default;
    const found = this.#harnesses.get(id);
    if (!found) throw new Error(`unknown harness: ${id}`);
    return found;
  }

  list(): Harness[] {
    return [...this.#harnesses.values()];
  }
}
