import { spawn } from "node:child_process";
import { openSync, closeSync, constants } from "node:fs";
import { access } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { connect, location, receive, write } from "./local.ts";
import type { Event, Location } from "./local.ts";
import { errorMessage, Model } from "./model.ts";

const prompt = "\n你 › ";
const print = (text: string) => process.stdout.write(text);
const clean = (text: string) => text.replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F]/gu, "");

async function configuredLauncher(path: string) {
  if (process.env.DOU_API_KEY || process.env.DOU_BASE_URL || process.env.DOU_MODEL) return false;
  try {
    await access(path, constants.X_OK);
    return true;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return false;
    throw error;
  }
}

async function attach(place: Location) {
  const tryConnect = async () => {
    try {
      return await connect(place.socket);
    } catch (error) {
      if (!["ENOENT", "ECONNREFUSED"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
    }
  };
  const live = await tryConnect();
  if (live) return live;

  const useLauncher = await configuredLauncher(place.launcher);
  if (!useLauncher) new Model(process.env.DOU_BASE_URL, process.env.DOU_MODEL, process.env.DOU_API_KEY);
  const app = process.env.DOU_HOST_APP || join(homedir(), "Applications/Dou.app");
  const executable = join(app, "Contents/MacOS/Dou");
  const script = fileURLToPath(new URL("./client.ts", import.meta.url));
  const hostArgs = [place.state, process.execPath, script, place.workspace];
  const log = join(place.state, "host.log");
  const fd = openSync(log, constants.O_WRONLY | constants.O_APPEND | constants.O_CREAT | constants.O_NOFOLLOW, 0o600);
  let exit: number | null | undefined;
  let failure: Error | undefined;
  try {
    const host = spawn(useLauncher ? place.launcher : executable, useLauncher ? [executable, ...hostArgs] : hostArgs, {
      detached: true,
      stdio: ["ignore", fd, fd],
      env: Object.fromEntries(
        ["HOME", "PATH", "TMPDIR", "DOU_STATE_DIR", "DOU_API_KEY", "DOU_BASE_URL", "DOU_MODEL"]
          .map(key => [key, process.env[key]]),
      ),
    });
    host.on("error", error => { failure = error; });
    host.on("exit", code => { exit = code; });
    host.unref();
  } finally {
    closeSync(fd);
  }
  const deadline = performance.now() + (useLauncher ? 30_000 : 6_000);
  while (performance.now() < deadline) {
    const live = await tryConnect();
    if (live) return live;
    if (failure) {
      if (!useLauncher && (failure as NodeJS.ErrnoException).code === "ENOENT") throw new Error("找不到 Dou.app，请先运行 ./bin/install-macos。");
      throw failure;
    }
    if (exit !== undefined && exit !== 0) break;
    await delay(100);
  }
  const action = useLauncher ? "Dou 未能通过本机启动器启动。" : "Dou 后台服务没能启动。";
  throw new Error(action + " 启动日志：" + log);
}

async function terminal(place: Location) {
  const socket = await attach(place);
  const input = createInterface({ input: process.stdin, terminal: false, crlfDelay: Infinity });
  let pending: { id: number; resolve: () => void } | undefined;
  let nextID = 0;
  let closing = false;
  const results: string[] = [];
  const flush = () => { for (const text of results.splice(0)) print("\n" + clean(text) + "\n"); };
  const disconnect = () => {
    if (closing) return;
    closing = true;
    input.close();
    pending?.resolve();
    socket.destroy();
  };
  const lost = () => {
    if (!closing) {
      console.error("\n与 Dou 的连接已断开。重新运行 dou 可查看任务状态。");
      process.exitCode = 1;
      disconnect();
    }
  };
  const interrupt = () => {
    if (pending) write(socket, { cancel: pending.id });
    else disconnect();
  };
  const ready = new Promise<void>(resolve => {
    socket.once("close", resolve);
    receive(socket, value => {
      const event = value as Event;
      switch (event.type) {
        case "snapshot":
          if (event.text) print("\n" + clean(event.text) + "\n");
          resolve();
          break;
        case "result":
          results.push(event.text);
          if (!pending && !closing) {
            flush();
            print(prompt);
          }
          break;
        case "text":
          if (pending?.id === event.id) print(clean(event.text));
          break;
        case "done":
          if (pending?.id === event.id) pending.resolve();
          break;
      }
    });
  });
  socket.on("close", lost);
  socket.on("error", lost);
  process.on("SIGINT", interrupt);
  process.on("SIGTERM", disconnect);
  process.on("SIGHUP", disconnect);
  console.log("Dou  ·  /tasks 任务进度  ·  /show 编号  ·  /stop 编号  ·  /new 新对话  ·  /quit 断开");
  try {
    await ready;
    if (closing) return;
    print(prompt);
    for await (const raw of input) {
      const line = raw.trim();
      if (closing || /^\/quit(?:\s|$)/u.test(line)) break;
      if (line) await new Promise<void>(resolve => {
        pending = { id: ++nextID, resolve };
        write(socket, { id: nextID, line });
      });
      pending = undefined;
      if (closing) break;
      flush();
      print(prompt);
    }
  } finally {
    disconnect();
    process.off("SIGINT", interrupt);
    process.off("SIGTERM", disconnect);
    process.off("SIGHUP", disconnect);
    print("\n");
  }
}

async function main() {
  const args = process.argv.slice(2).map(arg => /^-workspace(?:=|$)/u.test(arg) ? "-" + arg : arg);
  const { values } = parseArgs({ args, options: {
    workspace: { type: "string", default: "." },
    help: { type: "boolean", short: "h" },
    serve: { type: "boolean" },
  } });
  if (values.help) {
    console.log("Usage: dou [--workspace DIR]\n  DIR  包含 AGENTS.md 和 INDEX.md 的目录（默认当前目录）");
    return;
  }
  const place = await location(values.workspace);
  if (values.serve) {
    const { serve } = await import("./service.ts");
    await serve(place);
  } else {
    await terminal(place);
  }
}

try {
  await main();
} catch (error) {
  console.error("dou:", clean(errorMessage(error)));
  process.exitCode = 1;
}
