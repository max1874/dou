import { runLoop } from "./loop.ts";
import { Model } from "./model.ts";
import type { SdkCallbacks, SdkRequest, SdkResult } from "./types.ts";

export { Model } from "./model.ts";
export { runLoop } from "./loop.ts";
export { errorMessage, tool } from "./types.ts";
export type {
  ApprovalDecision,
  ApprovalRequest,
  Link,
  Message,
  Part,
  SdkCallbacks,
  SdkRequest,
  SdkResult,
  SdkToolCall,
  SdkToolResult,
  SdkTurn,
  Step,
  Tool,
  ToolCall,
} from "./types.ts";

export type DouSdkOptions = {
  baseUrl?: string;
  model?: string;
  apiKey?: string;
};

/**
 * First-party lightweight execution harness (`dou-sdk`).
 * Designed as an equal peer to external harnesses (`claude-sdk`, `codex-sdk`) behind Dou's `Harness` protocol.
 */
export class DouSdk {
  readonly id = "dou-sdk";
  readonly #model: Model;

  constructor(options: DouSdkOptions = {}) {
    this.#model = new Model(options.baseUrl, options.model, options.apiKey);
  }

  get name(): string {
    return this.#model.name;
  }

  run(signal: AbortSignal, request: SdkRequest, callbacks?: SdkCallbacks): Promise<SdkResult> {
    return runLoop(this.#model, signal, request, callbacks);
  }
}

export function createDouSdk(options: DouSdkOptions = {}): DouSdk {
  return new DouSdk(options);
}
