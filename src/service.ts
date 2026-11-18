import { lstat, unlink } from "node:fs/promises";
import { createServer } from "node:net";
import type { Socket } from "node:net";
import { once } from "node:events";
import { Router, Tasks } from "./agent.ts";
import type { Task } from "./agent.ts";
import { errorMessage, Model } from "./model.ts";
import { cited, Workspace } from "./workspace.ts";
import { openState, StateError } from "./state.ts";
import { connect, receive, write } from "./local.ts";
import type { Command, Location } from "./local.ts";

function taskResult(task: Task) {
  return `Dou #${task.id} · ${task.status}\n${task.result}` + cited(task.citations) +
    (task.changes.length ? "\n改动：" + [task.changes.join("、"), task.commit || (task.status === "已完成" ? "" : "未提交")].filter(Boolean).join(" · ") : "") +
    (task.sources.length ? "\n实际读取：" + task.sources.join(" → ") : "");
}

function taskList(list: readonly Task[]) {
  return list.map(task => {
    let status: string = task.status;
    if (task.status === "进行中") {
      if (task.attempts > 1) status += " · 重启后继续";
      if (task.step) status += ` · 第 ${task.step} 步`;
      if (task.sources.length) status += " · 已读 " + task.sources.at(-1);
    }
    return `Dou #${task.id} · ${status} · ${task.brief}`;
  }).join("\n");
}

export async function serve(location: Location) {
  const workspace = await Workspace.open(location.workspace);
  const model = new Model(process.env.DOU_BASE_URL, process.env.DOU_MODEL, process.env.DOU_API_KEY);
  const store = openState(location.state, location.workspace);
  const clients = new Set<Socket>();
  const tasks = new Tasks(workspace, model, store, task => {
    for (const client of clients) write(client, { type: "result", text: taskResult(task) });
  }, fail);
  const router = new Router(model, tasks, store, workspace);
  let turn: { client: Socket; id: number; controller: AbortController } | undefined;
  let fatal: unknown;
  let closing = false;
  const server = createServer(socket => {
    clients.add(socket);
    socket.on("error", () => {});
    socket.on("close", () => clients.delete(socket));
    const list = tasks.list();
    const latest = list.findLast(task => task.status === "已完成" || task.status === "未完成");
    const summary = taskList(list.filter(task => task !== latest)) + (latest ? "\n\n" + taskResult(latest) : "");
    write(socket, { type: "snapshot", text: summary.trimStart() });
    receive(socket, data => {
      const command = data as Command | null;
      if (!command || typeof command !== "object") return socket.destroy();
      if ("cancel" in command) {
        if (turn?.client === socket && turn.id === command.cancel) turn.controller.abort();
        return;
      }
      if (!Number.isSafeInteger(command.id) || typeof command.line !== "string") return socket.destroy();
      void answer(socket, command.id, command.line).catch(fail);
    });
  });

  async function answer(client: Socket, id: number, line: string) {
    const send = (text: string) => write(client, { type: "text", id, text });
    const [command, argument] = line.split(/\s+/u, 2);
    const taskID = Number(argument);
    const validID = argument && /^\d+$/u.test(argument) && Number.isSafeInteger(taskID) && taskID > 0;
    if (command === "/tasks") send((taskList(tasks.list()) || "还没有后台任务。") + "\n");
    else if (command === "/show") {
      const task = tasks.list().find(task => task.id === taskID);
      send((!validID ? "用法：/show 编号" : task ? (task.status === "进行中" ? taskList([task]) : taskResult(task)) : `没有任务 #${taskID}。`) + "\n");
    } else if (command === "/stop") {
      send((!validID ? "用法：/stop 编号" : tasks.stop(taskID) ? `Dou #${taskID} · 已停止` : `没有正在进行的任务 #${taskID}。`) + "\n");
    } else if (turn) send("Dou 正在回答另一条消息，请稍后再发。\n");
    else if (command === "/new") {
      router.reset();
      send("已开始新对话。\n");
    } else if (line) {
      const controller = new AbortController();
      turn = { client, id, controller };
      let streamed = false;
      try {
        const { task, citations } = await router.reply(controller.signal, line, text => {
          send((streamed ? "" : "Dou › ") + text);
          streamed = true;
        });
        if (streamed) send(cited(citations) + "\n");
        if (task) send(`Dou #${task.id} · 已在后台开始，可以继续聊。\n`);
      } catch (error) {
        if (error instanceof StateError) throw error;
        if (streamed) send("\n");
        send(controller.signal.aborted ? "已中断。\n" : "这轮没有完成：" + errorMessage(error) + "\n");
      } finally {
        turn = undefined;
      }
    }
    write(client, { type: "done", id });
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
    turn?.controller.abort();
    for (const client of clients) client.destroy();
    server.close();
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
    tasks.resume();
    await stopped;
  } finally {
    shutdown();
    await tasks.close();
    process.stdin.pause();
    process.stdin.off("end", shutdown);
    process.off("SIGTERM", shutdown);
    process.off("SIGINT", shutdown);
  }
  if (fatal) throw fatal;
}
