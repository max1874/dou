// Pure, symmetric execution harness protocol (docs/harness.md).
// Every SDK (`packages/dou-sdk`, future `claude-sdk`, `codex-sdk`) implements the exact same `Harness` interface:
// Dou Core never passes in-process JS tool callbacks; Dou-specific capabilities (`cite`, `recall`, `stop`, `schedule`)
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

// Structured human-in-the-loop approval request for external side-effect tools (docs/harness.md).
export type ApprovalRequest = {
  tool: string;
  summary: string;
  detail?: string;
};

export type ApprovalDecision = {
  allow: boolean;
  reason?: string;
};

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
};

export type HarnessModelEvent = {
  step: number;
  ms: number;
  usage?: Record<string, unknown>;
  content: string;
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
  /** Prepare the exact edit. Call the returned acknowledgement only after the file has been saved. */
  beforeFileWrite?: (path: string, original: { text: string; mode: number } | undefined,
    change: { content: string; edit?: { from: string; to: string } }) => Promise<void | (() => void)>;
  onSideEffect?: (effect: SideEffect) => void;
  onApproval?: (request: ApprovalRequest) => Promise<ApprovalDecision>;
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
