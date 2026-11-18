import { createInterface } from "node:readline";
import { parseArgs } from "node:util";
import { Router, Tasks } from "./agent.ts";
import type { Task } from "./agent.ts";
import { Model, errorMessage } from "./model.ts";
import { Workspace } from "./workspace.ts";

const prompt = "\n你 › ";
const print = (text: string) => process.stdout.write(text);
const clean = (text: string) => text.replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F]/gu, "");

async function main() {
  const args = process.argv.slice(2).map(arg => /^-workspace(?:=|$)/u.test(arg) ? "-" + arg : arg);
  const { values } = parseArgs({ args, options: {
    workspace: { type: "string", default: "." },
    help: { type: "boolean", short: "h" },
  } });
  if (values.help) {
    console.log("Usage: dou [--workspace DIR]\n  DIR  包含 AGENTS.md 和 INDEX.md 的目录（默认当前目录）");
    return;
  }
  const workspace = await Workspace.open(values.workspace);
  const model = new Model(process.env.DOU_BASE_URL, process.env.DOU_MODEL, process.env.DOU_API_KEY);
  const input = createInterface({ input: process.stdin, terminal: false, crlfDelay: Infinity });
  let turn: AbortController | undefined;
  let busy = false;
  let closing = false;
  const ready: Task[] = [];
  const flush = () => {
    for (const task of ready.splice(0)) {
      console.log(`\nDou #${task.id} · ${task.status}\n${clean(task.result)}`);
      if (task.sources.length) console.log("实际读取：" + clean(task.sources.join(" → ")));
    }
  };
  const tasks = new Tasks(workspace, model, task => {
    ready.push(task);
    if (!busy && !closing) {
      flush();
      print(prompt);
    }
  });
  const router = new Router(model, tasks);
  const interrupt = () => {
    if (turn) turn.abort();
    else shutdown();
  };
  const shutdown = () => {
    closing = true;
    turn?.abort();
    input.close();
  };
  process.on("SIGINT", interrupt);
  process.on("SIGTERM", shutdown);
  console.log("Dou  ·  /tasks 查阅进度  ·  /stop 编号  ·  /new 新对话  ·  /quit 退出");
  print(prompt);
  try {
    for await (const raw of input) {
      const line = raw.trim();
      const [command, argument] = line.split(/\s+/u, 2);
      if (closing || command === "/quit") break;
      busy = true;
      switch (command) {
        case "":
          break;
        case "/new":
          router.reset();
          console.log("已开始新对话。");
          break;
        case "/tasks": {
          const list = tasks.list();
          if (!list.length) console.log("还没有后台查阅。");
          for (const task of list) console.log(`Dou #${task.id} · ${task.status} · ${clean(task.brief)}`);
          break;
        }
        case "/stop": {
          const id = Number(argument);
          if (!argument || !/^\d+$/u.test(argument) || !Number.isSafeInteger(id) || id <= 0) console.log("用法：/stop 编号");
          else if (tasks.stop(id)) console.log(`Dou #${id} · 已停止`);
          else console.log(`没有正在查阅的任务 #${id}。`);
          break;
        }
        default: {
          turn = new AbortController();
          let streamed = false;
          try {
            const task = await router.reply(turn.signal, line, text => {
              if (!streamed) print("Dou › ");
              streamed = true;
              print(clean(text));
            });
            if (streamed) print("\n");
            if (task) console.log(`Dou #${task.id} · 正在后台查阅，可以继续聊。`);
          } catch (error) {
            if (streamed) print("\n");
            if (turn.signal.aborted) console.error("已中断。");
            else console.error("这轮没有完成：", clean(errorMessage(error)));
          } finally {
            turn = undefined;
          }
        }
      }
      busy = false;
      if (closing) break;
      flush();
      print(prompt);
    }
  } finally {
    shutdown();
    await tasks.close();
    process.off("SIGINT", interrupt);
    process.off("SIGTERM", shutdown);
    print("\n");
  }
}

try {
  await main();
} catch (error) {
  console.error("dou:", clean(errorMessage(error)));
  process.exitCode = 1;
}
