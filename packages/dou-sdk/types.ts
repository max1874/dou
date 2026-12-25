// Standalone types for `@dou/sdk`. Structurally identical to Dou's `Harness` contract with zero imports from `src/`.

export type ToolCall = {
  id: string;
  type: string;
  function: { name: string; arguments: string };
};

export type Part = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };

export type Message = {
  role: "system" | "user" | "assistant" | "tool";
  content?: string | Part[];
  tool_calls?: ToolCall[];
  tool_call_id?: string;
  // DeepSeek's thinking and its web searches, passed back unchanged within the task as the provider requires.
  reasoning_content?: string;
  server_tool_calls?: unknown[];
};

export type Link = { url: string; title: string };

export type Step = { name: string; subject: string };

export type Tool = {
  type: "function";
  function: { name: string; description: string; parameters: object };
};

export const tool = (name: string, description: string, required: string[], properties: object): Tool =>
  ({ type: "function", function: { name, description, parameters: { type: "object", required, additionalProperties: false, properties } } });

/** Why a turn failed, in Max's words: what happened, and what to do when sending it again would not help. The core
 * turns it into one sentence with what became of the reply (src/agent.ts). */
export class Failure extends Error {
  readonly what: string;
  readonly advice: string;

  constructor(what: string, advice = "") {
    super(advice ? `${what}。${advice}` : what);
    this.what = what;
    this.advice = advice;
  }
}

export function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

export type SideEffect = {
  tool: string;
  summary: string;
  path?: string;
};

export type HarnessCapabilities = {
  exec: boolean;
  skills: boolean;
  /** Reports named file writes and brackets each shell execution with beforeCommand. */
  reportsWorkspaceWrites?: boolean;
};

export type SkillMeta = {
  name: string;
  description: string;
  /** Absolute path to the SKILL.md file. */
  path: string;
  /** Absolute path to the skill directory containing SKILL.md. */
  dir: string;
};

export type ExecMode = "off" | "readonly" | "auto";

export type ExecClassification = {
  kind: "readonly" | "mutating" | "blocked";
  reason?: string;
};

export type ExecResult = {
  exitCode: number | null;
  signal: string | null;
  stdout: string;
  stderr: string;
  timedOut: boolean;
  truncated: boolean;
  ms: number;
};

export type SdkTurn = {
  prompt: string | Part[];
  reply: string;
};

export type SdkRequest = {
  system: string;
  history: SdkTurn[];
  prompt: string | Part[];
  cwd: string;
  env: Record<string, string>;
  /** Confines this turn: the only commands it may run. It has no web either. */
  confined?: RegExp;
};

export type SdkCallbacks = {
  onStart?: (messages: unknown) => void;
  onStepStart?: (step: number) => void;
  onText?: (delta: string) => void;
  onStep?: (step: Step) => void;
  // The model service cannot be reached and the run waits for it, with the reason in the user's words; no reason once it is back.
  onWaiting?: (reason?: string) => void;
  onLink?: (link: Link) => void;
  onModel?: (event: { step: number; ms: number; usage?: Record<string, unknown>; content: string; reasoning?: string; calls: unknown[]; links: Link[] }) => void;
  onTool?: (event: { step: number; name: string; arguments: string; ms: number; result?: string; error?: string }) => void;
  beforeCommand?: () => Promise<() => Promise<void>>;
  /** Called with a file's new content before it is saved; throwing refuses the write. */
  beforeFileWrite?: (path: string, content: string) => Promise<void>;
  onSideEffect?: (effect: SideEffect) => void;
  /** Called with what would be the final answer. A returned note is said to the model as the program's, and the turn goes on. */
  onFinish?: (text: string) => string | undefined;
};

export type SdkResult = {
  text: string;
  links: Link[];
};
