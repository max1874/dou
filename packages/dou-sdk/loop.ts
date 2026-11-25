import { classifyCommand, execToolDefinition, runExec, splitShellSegments } from "./exec.ts";
import { executeFsTool, fsToolDefinitions, isFsTool } from "./fs.ts";
import type { Model } from "./model.ts";
import { formatSkillsPrompt, loadSkillFile, skillToolDefinition } from "./skills.ts";
import { errorMessage } from "./types.ts";
import type { ExecMode, Link, Message, SdkCallbacks, SdkRequest, SdkResult, SkillMeta, Tool } from "./types.ts";

const defaultMaxSteps = 60;
// The last step's prompt. Hitting the limit used to throw "split it smaller" and drop everything done, including things
// created outside the notes (task 111, 2026-11-25: a Feishu Base and a shared form Max was never told about).
const wrapUp = "（程序提示：这件事能用的步数到了，这一步不能再调用工具。现在直接告诉用户：已经做完了什么（在笔记之外建的、改的东西都写上能找到它的名字、链接或 ID），还剩什么没做，并说一声要继续就告诉你。不要让用户把事情拆小。）";
const defaultMaxTokens = 16_384;
const maxToolOutputChars = 48_000;

export type LoopConfig = {
  execMode?: ExecMode;
  skills?: readonly SkillMeta[];
  skillDirs?: readonly string[];
  protectedFiles?: readonly string[];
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

// `dou-tool` subcommands (including `cd <dir> && dou-tool ...` or chained `dou-tool ... && dou-tool ...`) are quiet
// (`cite`/`schedule`) or emit their own semantic steps (`recall`/`stop`/`delegate`) from Dou Core.
export function isDouBridgeCommand(command: string): boolean {
  const segments = splitShellSegments(command.trim());
  let hasBridge = false;
  for (const seg of segments) {
    if (/^dou-tool(?:\s|$)/u.test(seg)) { hasBridge = true; continue; }
    if (/^cd(?:\s|$)/u.test(seg)) continue;
    return false;
  }
  return hasBridge;
}

// Generic multi-step agent loop for `@dou/sdk`: owns its own workspace file tools (`read`/`locate`/`grep`/`write`/`edit`),
// `skill` loader, and policy-checked `exec` — completely self-contained and symmetric with external SDKs.
export async function runLoop(
  model: Model,
  signal: AbortSignal,
  request: SdkRequest,
  callbacks: SdkCallbacks = {},
  config: LoopConfig = {},
): Promise<SdkResult> {
  const maxSteps = request.maxSteps ?? defaultMaxSteps;
  const skills = config.skills ?? [];
  const execEnabled = (config.execMode ?? "auto") !== "off";
  const skillsEnabled = skills.length > 0;
  const protectedFiles = new Set((config.protectedFiles ?? []).map(name => name.toLowerCase()));
  const readPaths = new Set<string>();

  const tools: Tool[] = [
    ...fsToolDefinitions,
    ...(skillsEnabled ? [skillToolDefinition] : []),
    ...(execEnabled ? [execToolDefinition] : []),
  ];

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

  const runFs = async (name: string, rawArgs: string) => {
    const started = performance.now();
    const args = parseJson(rawArgs);
    const subject = ["path", "words", "phrase", "query"].map(key => args[key]).filter(v => typeof v === "string").join(" ");
    callbacks.onStep?.({ name, subject });
    try {
      const value = await executeFsTool(name, args, {
        cwd: request.cwd,
        readPaths,
        protectedFiles,
        readonlyRoots: config.skillDirs,
        onBeforeWrite: (toolName, relPath) => callbacks.onSideEffect?.({ tool: toolName, summary: relPath, path: relPath }),
      });
      return { output: JSON.stringify(value), ms: Math.round(performance.now() - started) };
    } catch (error) {
      return { output: errorMessage(error), failed: true, ms: Math.round(performance.now() - started) };
    }
  };

  const runSkill = async (rawArgs: string) => {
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

  const runCommand = async (rawArgs: string) => {
    const started = performance.now();
    const args = parseJson(rawArgs);
    const command = typeof args.command === "string" ? args.command.trim() : "";
    const purpose = typeof args.purpose === "string" && args.purpose.trim() ? args.purpose.trim() : command.slice(0, 60);
    const timeoutMs = typeof args.timeout_ms === "number" ? args.timeout_ms : undefined;
    if (!isDouBridgeCommand(command)) callbacks.onStep?.({ name: "exec", subject: purpose });

    const classification = classifyCommand(command);
    if (classification.kind === "blocked") {
      return { output: `Command blocked by policy: ${classification.reason}`, failed: true, ms: Math.round(performance.now() - started) };
    }

    if (classification.kind === "mutating") {
      if (config.execMode === "readonly") {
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
      } else if (config.requireApprovalForWrites) {
        return {
          output: "Command requires user approval before running a mutating command, and no approval channel is attached.",
          failed: true,
          ms: Math.round(performance.now() - started),
        };
      }
      callbacks.onSideEffect?.({ tool: "exec", summary: `${purpose}: ${command.slice(0, 120)}` });
    }

    try {
      const res = await runExec({ command, cwd: request.cwd, timeoutMs, signal, extraEnv: request.env });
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
    const last = step === maxSteps;
    if (last) messages.push({ role: "user", content: wrapUp });

    const asked = performance.now();
    const { content, calls, usage, reasoning, server, links } = await model.complete(
      signal,
      messages,
      tools,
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
    if (!calls.length || last) {
      if (!content.trim()) throw new Error(last ? "这件事的步数用完了，没来得及说做到了哪儿" : "模型这次什么也没回，可以再试一次");
      return { text: content.trim(), links: collectedLinks };
    }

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
      const { output, failed, ms } = isFsTool(name)
        ? await runFs(name, rawArgs)
        : name === "skill" && skillsEnabled
          ? await runSkill(rawArgs)
          : name === "exec" && execEnabled
            ? await runCommand(rawArgs)
            : { output: `unknown tool: ${name}`, failed: true, ms: 0 };
      const bounded = boundToolOutput(output);
      callbacks.onTool?.({ step, name, arguments: rawArgs, ms, ...(failed ? { error: bounded } : { result: bounded }) });
      messages.push({ role: "tool", tool_call_id: call.id, content: bounded });
    }
  }

  throw new Error("unreachable: the last step always returns");
}
