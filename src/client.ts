import { spawn, type ChildProcess } from "node:child_process";
import { openSync, closeSync, constants } from "node:fs";
import { access, lstat, readFile, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { connect, location, receive, workspaceState, write } from "./local.ts";
import type { Event, Location, Output } from "./local.ts";
import { errorMessage } from "./harness.ts";
import { createDouSdk } from "../packages/dou-sdk/index.ts";

const prompt = "\n你 › ";
const print = (text: string) => process.stdout.write(text);
const clean = (text: string) => text.replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F]/gu, "");
const coreDirectory = fileURLToPath(new URL("../", import.meta.url));
const embedded = coreDirectory.endsWith("/Contents/Resources/DouCore/");

// What `work` finds, or nothing when the path it looks at does not exist.
async function unlessMissing<T>(work: Promise<T>) {
  try { return await work; } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}
const executable = async (path: string) => Boolean(await unlessMissing(access(path, constants.X_OK).then(() => true)));

async function configuredLauncher(path: string) {
  if (process.env.DOU_API_KEY || process.env.DOU_BASE_URL || process.env.DOU_MODEL) return false;
  return executable(path);
}

type Primary = "desktop" | "legacy";

function configDirectory() {
  return process.env.DOU_CONFIG_DIR || join(homedir(), ".config/dou");
}

// The launcher install-macos --autostart wrote, and the Mac app's copy of it: the Mac mini starts this way, its keys in the
// env file beside the launcher.
async function legacyInstallation(config: string, workspace?: string) {
  const saved = await unlessMissing(readFile(join(config, "autostart.primary"), "utf8")) ?? await unlessMissing(readFile(join(config, "autostart"), "utf8"));
  if (saved === undefined) return;
  const lines = saved.trimEnd().split("\n");
  if (workspace && lines[4] !== workspace) return;
  if (lines.length !== 5 || !lines.every(path => isAbsolute(path))) throw new Error("原来的 Dou 启动配置不完整。");
  return { state: lines[1]!, folder: lines[4]! };
}

async function selectedTerminal(requested?: string): Promise<{ place: Location; primary?: Primary }> {
  const config = configDirectory();
  // An unreadable or expired pairing still means this Mac is a client. Never read its credentials here.
  if (await unlessMissing(lstat(join(config, "remote.json")))) {
    throw new Error("这台 Mac 是副 Mac。请在 Dou.app 连接主 Mac，或在主 Mac 的终端使用 dou。");
  }
  const legacy = await legacyInstallation(config);
  let folder: unknown = legacy?.folder;
  if (!legacy) {
    const settings = await unlessMissing(readFile(join(config, "primary.json"), "utf8"));
    if (settings === undefined) {
      if (!requested) throw new Error("请先在 Dou.app 选择主 Mac 或配对已有的 Dou。开发工作区可用 --workspace 指定。");
      return { place: await location(requested) };
    }
    try { folder = JSON.parse(settings)?.folder; } catch { /* Report the configuration, never its contents. */ }
  }
  if (typeof folder !== "string" || !isAbsolute(folder)) throw new Error("Dou 的主 Mac 笔记位置无效，请打开 Dou.app 查看。");
  const place = await location(folder, legacy?.state ?? workspaceState(folder));
  if (requested && await realpath(requested) !== place.workspace) throw new Error("这台主 Mac 已选择笔记文件夹：" + place.workspace);
  return { place, primary: legacy ? "legacy" : "desktop" };
}

// Supervisors name the state. Those built before DOU_HOST_STATE pass the workspace their launcher names.
async function serveLocation(directory: string) {
  return location(directory, process.env.DOU_HOST_STATE || (await legacyInstallation(configDirectory(), directory))?.state);
}

async function desktopBundle() {
  if (embedded) return fileURLToPath(new URL("../../../../", import.meta.url));
  for (const app of ["/Applications/Dou.app", join(homedir(), "Applications/Dou.app")]) {
    if (await executable(join(app, "Contents/Helpers/DouHost"))) return app;
  }
}

async function attach(place: Location, primary?: Primary) {
  const tryConnect = async () => {
    try {
      return await connect(place.socket);
    } catch (error) {
      if (!["ENOENT", "ECONNREFUSED"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
    }
  };
  const live = await tryConnect();
  if (live) return live;

  const log = join(place.state, "host.log");
  const desktop = primary && await desktopBundle();
  let host: ChildProcess, useLauncher = false;
  if (desktop) {
    // The signed app alone retrieves its Keychain entry. open -gj launches it hidden without taking focus.
    const settings = ["HOME", "DOU_CONFIG_DIR", "DOU_STATE_DIR", "DOU_HTTP", "DOU_RELAY", "DOU_LAN"];
    const isolation = process.env.DOU_CONFIG_DIR || process.env.DOU_STATE_DIR
      ? settings.flatMap(key => process.env[key] ? ["--env", key + "=" + process.env[key]] : []) : [];
    host = spawn("/usr/bin/open", ["-gj", ...isolation, "-a", desktop], { stdio: "ignore" });
  } else {
    if (primary === "desktop") throw new Error("找不到带有主 Mac 服务的 Dou.app，请从安装的 Dou.app 运行 dou。");
    useLauncher = await configuredLauncher(place.launcher);
    if (!useLauncher) createDouSdk({ baseUrl: process.env.DOU_BASE_URL, model: process.env.DOU_MODEL, apiKey: process.env.DOU_API_KEY });
    const app = process.env.DOU_HOST_APP || join(homedir(), "Applications/Dou Host.app");
    const executable = join(app, "Contents/MacOS/Dou");
    const script = fileURLToPath(new URL("./client.ts", import.meta.url));
    const hostArgs = [place.state, process.execPath, script, place.original];
    const fd = openSync(log, constants.O_WRONLY | constants.O_APPEND | constants.O_CREAT | constants.O_NOFOLLOW, 0o600);
    try {
      host = spawn(useLauncher ? place.launcher : executable, useLauncher ? [executable, ...hostArgs] : hostArgs, {
        detached: true,
        stdio: ["ignore", fd, fd],
        env: Object.fromEntries(
          ["HOME", "PATH", "TMPDIR", "DOU_CONFIG_DIR", "DOU_STATE_DIR", "DOU_HOST_APP", "DOU_API_KEY", "DOU_BASE_URL", "DOU_MODEL", "DOU_HTTP", "DOU_RELAY", "DOU_LAN"]
            .map(key => [key, process.env[key]]),
        ),
      });
    } finally { closeSync(fd); }
  }
  let failure: Error | undefined;
  host.on("error", error => { failure = error; });
  host.unref();
  const deadline = performance.now() + (desktop || useLauncher ? 30_000 : 6_000);
  while (performance.now() < deadline) {
    const live = await tryConnect();
    if (live) return live;
    if (failure) {
      if (!desktop && !useLauncher && (failure as NodeJS.ErrnoException).code === "ENOENT") throw new Error("找不到 Dou Host.app，请先运行 ./bin/install-macos。");
      throw failure;
    }
    if (host.exitCode !== null && host.exitCode !== 0) break;
    await delay(100);
  }
  const action = desktop ? "主 Mac 的 Dou 未能启动，请打开 Dou.app 查看。" : "Dou 后台服务没能启动。";
  throw new Error(action + " 启动日志：" + log);
}

async function terminal(place: Location, primary?: Primary) {
  const socket = await attach(place, primary);
  const input = createInterface({ input: process.stdin, terminal: false, crlfDelay: Infinity });
  // The task now in the conversation, as the service last reported it; lines typed meanwhile wait in the service's queue.
  let busy: number | undefined;
  let closing = false;
  const results: Output[] = [];
  const display = (event: Output) => print(event.type === "text" ? clean(event.text) : "\n" + clean(event.text) + "\n");
  const disconnect = () => {
    if (closing) return;
    closing = true;
    input.close();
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
    if (busy !== undefined) write(socket, { interrupt: busy });
    else disconnect();
  };
  const ready = new Promise<void>(resolve => {
    socket.once("close", resolve);
    receive(socket, value => {
      const event = value as Event;
      switch (event.type) {
        case "snapshot":
          if (event.text) display(event);
          resolve();
          break;
        case "busy":
          busy = event.id;
          break;
        case "text":
          display(event);
          break;
        case "result":
          results.push(event);
          break;
        case "idle":
          busy = undefined;
          for (const result of results.splice(0)) display(result);
          print(prompt);
          break;
      }
    });
  });
  socket.on("close", lost);
  socket.on("error", lost);
  process.on("SIGINT", interrupt);
  process.on("SIGTERM", disconnect);
  process.on("SIGHUP", disconnect);
  console.log("Dou  ·  Ctrl+C 打断正在做的事  ·  Ctrl+D 离开（Dou 照常在）");
  try {
    await ready;
    for await (const raw of input) {
      const line = raw.trim();
      if (closing) break;
      if (!line) {
        if (busy === undefined) print(prompt);
        continue;
      }
      write(socket, { line });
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
  if (embedded) {
    // A migrated legacy supervisor can still start this script with only the system PATH.
    const bin = join(coreDirectory, "bin");
    process.env.PATH = [bin, ...(process.env.PATH ?? "/usr/bin:/bin").split(":").filter(path => path !== bin)].join(":");
  }
  const args = process.argv.slice(2).map(arg => /^-workspace(?:=|$)/u.test(arg) ? "-" + arg : arg);
  const { values } = parseArgs({ args, options: {
    workspace: { type: "string" },
    help: { type: "boolean", short: "h" },
    serve: { type: "boolean" },
    "prepare-workspace": { type: "boolean" },
    "author-name": { type: "string" },
    "author-email": { type: "string" },
  } });
  if (values.help) {
    console.log("Usage: dou [--workspace DIR]\n  默认连接这台主 Mac 在 Dou.app 中选择的笔记。未配置的开发环境可用 --workspace 指定目录。");
    return;
  }
  // Supervisors and the setup screen invoke client.ts directly. A user-facing CLI
  // with explicit development flags must still respect this Mac's selected role.
  if ((values.serve || values["prepare-workspace"]) && await realpath(process.argv[1]!) !== fileURLToPath(import.meta.url)) {
    if ((await selectedTerminal(values.workspace)).primary) throw new Error("这台主 Mac 已配置，请直接运行 dou 连接它。");
  }
  if (values["prepare-workspace"]) {
    const { prepareWorkspace } = await import("./service.ts");
    await prepareWorkspace(values.workspace ?? ".", values["author-name"], values["author-email"]);
    return;
  }
  if (values.serve) {
    const { serve } = await import("./service.ts");
    await serve(await serveLocation(values.workspace ?? "."));
  } else {
    const { place, primary } = await selectedTerminal(values.workspace);
    await terminal(place, primary);
  }
}

try {
  await main();
} catch (error) {
  console.error("dou:", clean(errorMessage(error)));
  process.exitCode = (error as NodeJS.ErrnoException).code === "DOU_GIT_IDENTITY" ? 78 : 1;
}
