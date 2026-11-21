import { classifyCommand, execToolDefinition, runExec } from "./exec.ts";
import type { Model } from "./model.ts";
import { formatSkillsPrompt, loadSkillFile, skillToolDefinition } from "./skills.ts";
import { errorMessage } from "./types.ts";
import type { ExecMode, Link, Message, SdkCallbacks, SdkRequest, SdkResult, SkillMeta, Tool } from "./types.ts";

const defaultMaxSteps = 24;
const defaultMaxTokens = 16_384;
const maxToolOutputChars = 48_000;

export type LoopBuiltins = {
  cwd?: string;
  execMode?: ExecMode;
  skills?: readonly SkillMeta[];
  requireApprovalForWrites?: boolean;
};

function sanitizeForTrace(messages: readonly Message[]) {
  return messages.map(message =>
    Array.isArray(message.content)
      ? { ...message, content: message.content.map(part => part.type === "text" ? part : { type: "image" }) }
      : message,
  );
}

function parseJson(raw: string): Record<string, unknown> {
  try {
    const value = JSON.parse(raw) as unknown;
    if (value && typeof value === "object") return value as Record<string, unknown>;
  } catch {}
  return {};
}

function boundToolOutput(output: string): string {
  if (output.length <= maxToolOutputChars) return output;
  const head = Math.floor(maxToolOutputChars * 0.5);
  const tail = maxToolOutputChars - head;
  return `${output.slice(0, head)}\n…（工具输出过长，已省略 ${output.length - maxToolOutputChars} 字）…\n${output.slice(-tail)}`;
}

// Generic multi-step agent loop: merges caller tools with SDK built-in `skill` and `exec` tools,
// streams text and search steps, enforces exec policy/approval/side-effect callbacks, and stops on plain-text answer.
export async function runLoop(
  model: Model,
  signal: AbortSignal,
  request: SdkRequest,
  callbacks: SdkCallbacks = {},
  builtins: LoopBuiltins = {},
): Promise<SdkResult> {
  const maxSteps = request.maxSteps ?? defaultMaxSteps;
  const skills = builtins.skills ?? [];
  const execEnabled = (builtins.execMode ?? "off") !== "off" && Boolean(builtins.cwd);
  const skillsEnabled = skills.length > 0;

  const declaredNames = new Set(request.tools.map(t => t.function.name));
  const extraTools: Tool[] = [];
  if (skillsEnabled && !declaredNames.has("skill")) extraTools.push(skillToolDefinition);
  if (execEnabled && !declaredNames.has("exec")) extraTools.push(execToolDefinition);
  const allTools = [...request.tools, ...extraTools];

  const skillPrompt = skillsEnabled ? formatSkillsPrompt(skills) : "";
  const system = skillPrompt ? `${request.system}\n\n${skillPrompt}` : request.system;

  const messages: Message[] = [
    { role: "system", content: system },
    ...request.history.flatMap(turn => [
      { role: "user" as const, content: turn.prompt },
      { role: "assistant" as const, content: turn.reply },
    ]),
    { role: "user", content: request.prompt },
  ];

  callbacks.onStart?.(sanitizeForTrace(messages));

  const runBuiltinSkill = async (rawArgs: string) => {
    const started = performance.now();
    const args = parseJson(rawArgs);
    const name = typeof args.name === "string" ? args.name.trim() : "";
    const file = typeof args.file === "string" ? args.file : undefined;
    callbacks.onStep?.({ name: "skill", subject: file ? `${name}/${file}` : name });
    try {
      const value = loadSkillFile(skills, name, file);
      return { output: JSON.stringify(value), ms: Math.round(performance.now() - started) };
    } catch (error) {
      return { output: errorMessage(error), failed: true, ms: Math.round(performance.now() - started) };
    }
  };

  const runBuiltinExec = async (rawArgs: string) => {
    const started = performance.now();
    const args = parseJson(rawArgs);
    const command = typeof args.command === "string" ? args.command.trim() : "";
    const purpose = typeof args.purpose === "string" && args.purpose.trim() ? args.purpose.trim() : command.slice(0, 60);
    const timeoutMs = typeof args.timeout_ms === "number" ? args.timeout_ms : undefined;
    callbacks.onStep?.({ name: "exec", subject: purpose });

    const classification = classifyCommand(command);
    if (classification.kind === "blocked") {
      return { output: `Command blocked by policy: ${classification.reason}`, failed: true, ms: Math.round(performance.now() - started) };
    }

    if (classification.kind === "mutating") {
      if (builtins.execMode === "readonly") {
        return {
          output: "Command refused: exec is running in readonly mode and this command may have side effects.",
          failed: true,
          ms: Math.round(performance.now() - started),
        };
      }
      if (callbacks.onApproval) {
        const decision = await callbacks.onApproval({ tool: "exec", summary: purpose, detail: command });
        if (!decision.allow) {
          return {
            output: `Command declined by user${decision.reason ? ": " + decision.reason : ""}`,
            failed: true,
            ms: Math.round(performance.now() - started),
          };
        }
      } else if (builtins.requireApprovalForWrites) {
        return {
          output: "Command requires user approval before running a mutating command, and no approval channel is attached.",
          failed: true,
          ms: Math.round(performance.now() - started),
        };
      }
      // Record the side effect BEFORE executing so a crash mid-command never triggers a blind replay.
      callbacks.onSideEffect?.({ tool: "exec", summary: `${purpose}: ${command.slice(0, 120)}` });
    }

    try {
      const res = await runExec({ command, cwd: builtins.cwd!, timeoutMs, signal });
      const failed = res.timedOut || res.exitCode !== 0;
      return {
        output: JSON.stringify({
          exit_code: res.exitCode,
          ...(res.signal ? { signal: res.signal } : {}),
          ...(res.timedOut ? { timed_out: true } : {}),
          ...(res.truncated ? { truncated: true } : {}),
          ...(res.stdout ? { stdout: res.stdout } : {}),
          ...(res.stderr ? { stderr: res.stderr } : {}),
        }),
        failed,
        ms: res.ms,
      };
    } catch (error) {
      if (signal.aborted) throw error;
      return { output: errorMessage(error), failed: true, ms: Math.round(performance.now() - started) };
    }
  };

  const collectedLinks: Link[] = [];
  for (let step = 1; step <= maxSteps; step++) {
    signal.throwIfAborted();
    callbacks.onStepStart?.(step);

    const asked = performance.now();
    const { content, calls, usage, reasoning, server, links } = await model.complete(
      signal,
      messages,
      allTools,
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
      const { output, failed, ms } = name === "skill" && skillsEnabled && !declaredNames.has("skill")
        ? await runBuiltinSkill(rawArgs)
        : name === "exec" && execEnabled && !declaredNames.has("exec")
          ? await runBuiltinExec(rawArgs)
          : await request.execute({ name, rawArgs }, signal);
      const bounded = boundToolOutput(output);
      callbacks.onTool?.({ step, name, arguments: rawArgs, ms, ...(failed ? { error: bounded } : { result: bounded }) });
      messages.push({ role: "tool", tool_call_id: call.id, content: bounded });
    }
  }

  throw new Error("这件事的步数已达上限，请把它拆小一些");
}
