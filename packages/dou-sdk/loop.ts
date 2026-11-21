import type { Model } from "./model.ts";
import type { Link, Message, SdkCallbacks, SdkRequest, SdkResult } from "./types.ts";

const defaultMaxSteps = 24;
const defaultMaxTokens = 16_384;

function sanitizeForTrace(messages: readonly Message[]) {
  return messages.map(message =>
    Array.isArray(message.content)
      ? { ...message, content: message.content.map(part => part.type === "text" ? part : { type: "image" }) }
      : message,
  );
}

// Generic multi-step agent loop: sends messages to `model`, streams text and provider search steps, executes declared tools,
// and stops when the model answers without tool calls or `maxSteps` is reached.
export async function runLoop(
  model: Model,
  signal: AbortSignal,
  request: SdkRequest,
  callbacks: SdkCallbacks = {},
): Promise<SdkResult> {
  const maxSteps = request.maxSteps ?? defaultMaxSteps;
  const messages: Message[] = [
    { role: "system", content: request.system },
    ...request.history.flatMap(turn => [
      { role: "user" as const, content: turn.prompt },
      { role: "assistant" as const, content: turn.reply },
    ]),
    { role: "user", content: request.prompt },
  ];

  callbacks.onStart?.(sanitizeForTrace(messages));

  const collectedLinks: Link[] = [];
  for (let step = 1; step <= maxSteps; step++) {
    signal.throwIfAborted();
    callbacks.onStepStart?.(step);

    const asked = performance.now();
    const { content, calls, usage, reasoning, server, links } = await model.complete(
      signal,
      messages,
      request.tools,
      text => { if (text) callbacks.onText?.(text); },
      defaultMaxTokens,
      search => callbacks.onStep?.(search),
    );
    callbacks.onModel?.({ step, ms: Math.round(performance.now() - asked), usage, content, calls, links });
    signal.throwIfAborted();

    for (const link of links) {
      if (!collectedLinks.some(({ url }) => url === link.url)) {
        collectedLinks.push(link);
        callbacks.onLink?.(link);
      }
    }

    // The final answer is the last step's text; intermediate pre-tool text was streamed live.
    if (!calls.length) {
      if (!content.trim()) throw new Error("模型没有返回正文");
      return { text: content.trim(), links: collectedLinks };
    }
    if (step === maxSteps) break;

    messages.push({
      role: "assistant",
      ...(content ? { content } : {}),
      tool_calls: calls,
      ...(reasoning ? { reasoning_content: reasoning } : {}),
      ...(server ? { server_tool_calls: server } : {}),
    });

    for (const call of calls) {
      signal.throwIfAborted();
      const { name, arguments: rawArgs } = call.function;
      const { output, failed, ms } = await request.execute({ name, rawArgs }, signal);
      callbacks.onTool?.({ step, name, arguments: rawArgs, ms, ...(failed ? { error: output } : { result: output }) });
      messages.push({ role: "tool", tool_call_id: call.id, content: output });
    }
  }

  throw new Error("这件事的步数已达上限，请把它拆小一些");
}
