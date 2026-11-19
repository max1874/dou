import { lstat, unlink } from "node:fs/promises";
import { createServer } from "node:net";
import type { Socket } from "node:net";
import { once } from "node:events";
import { Agent } from "./agent.ts";
import type { Task } from "./agent.ts";
import { errorMessage, Model } from "./model.ts";
import { cited, Workspace } from "./workspace.ts";
import { openState, StateError } from "./state.ts";
import { connect, receive, write } from "./local.ts";
import type { Command, Event, Location } from "./local.ts";
import { Trace } from "./trace.ts";
import type { Entry } from "./trace.ts";
import { Feishu } from "./feishu.ts";
import type { Message } from "./feishu.ts";

const changed = (task: Task) => task.changes.length
  ? "\n改动：" + [task.changes.join("、"), task.commit || (task.status === "已完成" ? "" : "未提交")].filter(Boolean).join(" · ") : "";

function taskResult(task: Task) {
  return `Dou #${task.id} · ${task.status}\n${task.result}` + cited(task.citations) + changed(task) +
    (task.sources.length ? "\n实际读取：" + task.sources.join(" → ") : "");
}

// The end of a reply the user watched being written: its text is already on screen.
function replyEnd(task: Task) {
  const outcome = task.status === "已完成" ? "" : task.status === "已停止" ? "\n已中断。" : "\n这轮没有完成：" + task.result;
  return outcome + cited(task.citations) + changed(task) + "\n";
}

// A Feishu answer is the whole reply in one message: nobody watched it being written.
function answer(task: Task) {
  const reply = task.status === "已完成" ? task.result
    : task.status === "已停止" ? "已中断。" + (task.result ? "中断前说到：\n" + task.result : "")
    : "这件事没有完成：" + task.result;
  return reply + cited(task.citations) + changed(task);
}

const ended = (task: Task) => task.status !== "进行中" && task.status !== "排队中";

function taskList(list: readonly Task[]) {
  return list.map(task => {
    let status: string = task.status;
    if (task.status === "排队中") return `Dou #${task.id} · 排队中 · ${task.prompt}`;
    if (task.status === "进行中") {
      if (!task.background) status += " · 在对话里";
      if (task.attempts > 1) status += " · 重启后继续";
      if (task.step) status += ` · 第 ${task.step} 步`;
      if (task.sources.length) status += " · 已读 " + task.sources.at(-1);
    }
    return `Dou #${task.id} · ${status} · ${task.prompt}`;
  }).join("\n");
}

const seconds = (ms: number) => (ms / 1000).toFixed(1) + "s";

// One line per step, timed from the start of the task, so where the time went is visible at a glance.
function traceText(task: Task | undefined, entries: Entry[]) {
  if (!task || !entries.length) return task ? `任务 #${task.id} 没有记录。` : "没有这个任务。";
  const begin = Date.parse(entries[0]!.time);
  const tokens = (entry: Entry, key: string) => Number((entry.usage as Record<string, unknown> | undefined)?.[key] ?? 0);
  const models = entries.filter(entry => entry.kind === "model");
  const lines = entries.map(entry => {
    const at = ("+" + seconds(Date.parse(entry.time) - begin)).padStart(8);
    switch (entry.kind) {
      case "start": return `${at}  开始${Number(entry.attempt) > 1 ? `（第 ${entry.attempt} 次）` : ""} · ${(entry.messages as unknown[]).length} 条消息`;
      case "model": {
        const calls = (entry.calls as { function: { name: string } }[]).map(call => call.function.name);
        return `${at}  模型 ${seconds(Number(entry.ms))} · 输入 ${tokens(entry, "prompt_tokens")} 输出 ${tokens(entry, "completion_tokens")} → ${calls.join(", ") || "回答"}`;
      }
      case "tool": return `${at}  ${entry.name} ${Number(entry.ms)}ms${entry.error ? " · 失败：" + entry.error : ""}`;
      case "background": return `${at}  转到后台（${entry.reason === "auto" ? "自动" : "手动"}）`;
      case "pull": return `${at}  没拉到最新笔记：${entry.error}`;
      default: return `${at}  结束 · ${entry.status}`;
    }
  });
  const total = models.reduce((sum, entry) => sum + tokens(entry, "prompt_tokens"), 0);
  const output = models.reduce((sum, entry) => sum + tokens(entry, "completion_tokens"), 0);
  return `Dou #${task.id} · ${task.status} · ${task.prompt}\n模型 ${models.length} 次 · 工具 ${entries.filter(entry => entry.kind === "tool").length} 次 · ` +
    `输入 ${total} 输出 ${output} token\n` + lines.join("\n");
}

export async function serve(location: Location) {
  const workspace = await Workspace.open(location.workspace);
  const model = new Model(process.env.DOU_BASE_URL, process.env.DOU_MODEL, process.env.DOU_API_KEY);
  const store = openState(location.state, location.workspace);
  const trace = new Trace(location.state);
  const clients = new Set<Socket>();
  // Whether the conversation's output stopped mid-line, so a command's reply starts on a line of its own.
  let midLine = false;
  const broadcast = (event: Event) => {
    if (event.type === "text") midLine = !event.text.endsWith("\n");
    for (const client of clients) write(client, event);
  };
  const idle = () => { if (!agent.busy) broadcast({ type: "idle" }); };
  const agent: Agent = new Agent(workspace, model, store, trace, {
    text: text => broadcast({ type: "text", text }),
    started: task => {
      broadcast({ type: "busy", id: task.id });
      broadcast({ type: "text", text: "Dou › " });
    },
    moved: task => {
      broadcast({ type: "text", text: `\nDou #${task.id} · 转到后台继续，做完告诉你。\n` });
      idle();
    },
    finished: task => {
      broadcast(task.background ? { type: "result", text: taskResult(task) } : { type: "text", text: replyEnd(task) });
      if (task.origin) answerAll();
      else if (clients.size) agent.deliver([task]);
      idle();
    },
  }, fail);

  // Tasks asked on Feishu are answered there, whoever else is watching. An answer Feishu could not take yet is sent again
  // a minute later and after a restart, under the same key so it arrives once.
  let feishu: Feishu | undefined;
  const sending = new Set<number>();
  const answerAll = () => {
    for (const task of agent.list()) {
      if (!feishu || !task.origin || task.delivered || !ended(task) || sending.has(task.id)) continue;
      sending.add(task.id);
      feishu.reply(task.origin, answer(task), "r-" + task.origin)
        .then(() => {
          agent.deliver([task]);
          feishu?.done(task.origin!);
        }, error => console.error("Dou could not answer on Feishu yet:", errorMessage(error)))
        .catch(fail)
        .finally(() => sending.delete(task.id));
    }
  };
  const retry = setInterval(answerAll, 60_000);
  const fromFeishu = ({ id, text }: Message) => {
    // A message Feishu delivers again after a restart is already a task.
    if (agent.list().some(task => task.origin === id)) return;
    // A command's reply ends the message; a queued task's notice does not, its answer will.
    const reply = (text: string) => void feishu?.reply(id, text, "c-" + id)
      .then(() => { if (!agent.list().some(task => task.origin === id && !ended(task))) feishu?.done(id); })
      .catch(error => console.error("Dou could not reply on Feishu:", errorMessage(error)));
    if (!text.trim()) return reply("现在只看得懂文字消息。");
    feishu?.react(id);
    try {
      command(text.trim(), reply, id);
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      reply(errorMessage(error));
    }
  };
  let fatal: unknown;
  let closing = false;
  const server = createServer(socket => {
    clients.add(socket);
    socket.on("error", () => {});
    socket.on("close", () => clients.delete(socket));
    // What happened while no terminal was connected: tasks under way, and every ended task the user has not seen.
    const list = agent.list();
    const unseen = list.filter(task => !task.delivered && !task.origin && ended(task));
    const summary = [taskList(list.filter(task => task.status === "进行中" || task.status === "排队中")), ...unseen.map(taskResult)];
    write(socket, { type: "snapshot", text: summary.filter(Boolean).join("\n\n") });
    // A state file that cannot be saved stops the service; any other error is the client's to see.
    const guard = (work: () => void) => {
      try {
        work();
      } catch (error) {
        if (error instanceof StateError) return fail(error);
        write(socket, { type: "text", text: errorMessage(error) + "\n" });
        if (!agent.busy) write(socket, { type: "idle" });
      }
    };
    guard(() => agent.deliver(unseen));
    const current = agent.current;
    if (current) {
      write(socket, { type: "busy", id: current.id });
      write(socket, { type: "text", text: `Dou #${current.id} › ` });
    } else if (!agent.busy) write(socket, { type: "idle" });
    receive(socket, data => {
      const input = data as Command | null;
      if (!input || typeof input !== "object") return socket.destroy();
      if ("interrupt" in input) {
        if (!Number.isSafeInteger(input.interrupt)) return socket.destroy();
        return guard(() => agent.interrupt(input.interrupt));
      }
      if (typeof input.line !== "string") return socket.destroy();
      guard(() => command(input.line.trim(), text => {
        write(socket, { type: "text", text: (agent.busy && midLine ? "\n" : "") + text + "\n" });
        if (!agent.busy) write(socket, { type: "idle" });
      }));
    });
  });

  // A line from either entrance; `origin` is the Feishu message it came in.
  function command(line: string, reply: (text: string) => void, origin?: string) {
    const [name, argument] = line.split(/\s+/u, 2);
    const id = Number(argument);
    const validID = argument && /^\d+$/u.test(argument) && Number.isSafeInteger(id) && id > 0;
    const find = (id: number) => agent.list().find(task => task.id === id);
    switch (name) {
      case "/tasks": return reply(taskList(agent.list().filter(task => task.background || task.status === "排队中")) || "还没有后台任务。");
      case "/show": {
        const task = validID ? find(id) : undefined;
        return reply(!validID ? "用法：/show 编号" : !task ? `没有任务 #${id}。` : task.status === "进行中" || task.status === "排队中" ? taskList([task]) : taskResult(task));
      }
      case "/stop": return reply(!validID ? "用法：/stop 编号" : agent.stop(id) ? `Dou #${id} · 已停止` : `没有正在进行或排队的任务 #${id}。`);
      case "/bg": {
        // A terminal sees the move in the conversation itself.
        if (agent.background("manual")) return origin ? reply("已转到后台，做完告诉你。") : undefined;
        return reply(agent.busy ? "后台已经有两件事在做，先等一件做完，或用 /stop 停掉一件。" : "现在没有正在做的事。");
      }
      case "/trace": {
        const task = argument ? (validID ? find(id) : undefined) : agent.list().at(-1);
        return reply(argument && !validID ? "用法：/trace [编号]" : traceText(task, task ? trace.read(task.id) : []));
      }
      case "/new":
        if (agent.busy) return reply("Dou 正在做一件事，做完或用 /bg 转到后台后再开新对话。");
        agent.reset();
        return reply("已开始新对话。");
    }
    if (line.startsWith("/")) return reply("没有这个命令。可用：/tasks /show /stop /bg /trace /new /quit");
    const task = agent.send(line, origin);
    if (task.status === "排队中") reply(`（#${task.id} 已排队，前面的做完或转到后台后处理；/stop ${task.id} 可取消）`);
  }

  let stop!: () => void;
  const stopped = new Promise<void>(resolve => { stop = resolve; });
  function fail(error: unknown) {
    fatal = error;
    shutdown();
  }
  const shutdown = () => {
    if (closing) return;
    closing = true;
    for (const client of clients) client.destroy();
    server.close();
    clearInterval(retry);
    feishu?.close();
    stop();
  };
  try {
    const info = await lstat(location.socket);
    if (!info.isSocket()) throw new Error("Dou 的连接路径被占用。");
    try {
      const existing = await connect(location.socket);
      existing.destroy();
      throw new Error("Dou 已在这个工作区运行。");
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code === "ECONNREFUSED") await unlink(location.socket);
      else if (code !== "ENOENT") throw error;
    }
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
  process.umask(0o077);
  process.once("SIGTERM", shutdown);
  process.once("SIGINT", shutdown);
  process.stdin.once("end", shutdown);
  process.stdin.resume();
  try {
    server.listen(location.socket);
    await once(server, "listening");
    await agent.resume();
    feishu = await Feishu.open(fromFeishu);
    if (closing) feishu?.close();
    answerAll();
    await stopped;
  } finally {
    shutdown();
    await agent.close();
    process.stdin.pause();
    process.stdin.off("end", shutdown);
    process.off("SIGTERM", shutdown);
    process.off("SIGINT", shutdown);
  }
  if (fatal) throw fatal;
}
