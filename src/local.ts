import { createHash } from "node:crypto";
import { lstat, mkdir, readFile, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { basename, dirname, join } from "node:path";
import { createConnection } from "node:net";
import type { Socket } from "node:net";

export function workspaceState(workspace: string, base = process.env.DOU_STATE_DIR || join(homedir(), ".local/state/dou")) {
  const key = createHash("sha256").update(workspace).digest("hex").slice(0, 20);
  return join(base, key);
}

export type Location = Awaited<ReturnType<typeof location>>;

// The first selection names the state (history, tasks, pairings, lock) for the lifetime of this Dou. When the notes go
// missing the owner picks them again in the Mac app, which records the new place in notebook.json, and Dou carries on there.
export async function location(directory: string, expectedState?: string) {
  const selected = expectedState ? directory : await realpath(directory);
  const state = expectedState ?? workspaceState(selected);
  const base = dirname(state);
  const launcher = join(homedir(), ".config/dou", basename(state), "start-host");
  await mkdir(base, { recursive: true, mode: 0o700 });
  await mkdir(state, { recursive: true, mode: 0o700 });
  for (const path of [base, state]) {
    const info = await lstat(path);
    if (!info.isDirectory() || info.uid !== process.getuid?.() || (info.mode & 0o077)) {
      throw new Error("Dou 状态目录必须仅当前用户可访问：" + path);
    }
  }
  const socket = join(await realpath(state), "dou.sock");
  if (process.platform === "darwin" && Buffer.byteLength(socket) > 103) {
    throw new Error("Dou 状态目录路径过长，请用 DOU_STATE_DIR 指定较短的目录。");
  }
  const recorded: { original?: unknown; path?: unknown } | undefined = await readFile(join(state, "notebook.json"), "utf8")
    .then(JSON.parse, error => { if (error.code !== "ENOENT") throw error; });
  const original = typeof recorded?.original === "string" ? recorded.original : selected;
  const path = typeof recorded?.path === "string" ? recorded.path : original;
  const workspace = await realpath(path).catch(() => {
    throw new Error(`找不到笔记文件夹 ${path}。请在主 Mac 的 Dou 里重新选择它现在的位置。`);
  });
  return { workspace, original, state, socket, launcher };
}

export type Command = { line: string } | { interrupt: number };
export type Output = { type: "snapshot" | "text" | "result"; text: string };
// `busy` names the task now in the conversation; `text` continues its output; `result` is an ended task the user did not
// watch; `idle` means the conversation is free.
export type Event =
  | Output
  | { type: "busy"; id: number }
  | { type: "idle" };

export function write(socket: Socket, message: Command | Event) {
  if (!socket.destroyed && socket.writable) {
    if (socket.writableLength > 1 << 20) socket.destroy();
    else socket.write(JSON.stringify(message) + "\n");
  }
}

export function receive(socket: Socket, handle: (value: unknown) => void) {
  socket.setEncoding("utf8");
  let pending = "";
  socket.on("data", (data: string) => {
    pending += data;
    let end: number;
    while ((end = pending.indexOf("\n")) >= 0) {
      if (end > 1 << 20) return void socket.destroy();
      const line = pending.slice(0, end);
      pending = pending.slice(end + 1);
      try {
        handle(JSON.parse(line));
      } catch {
        socket.destroy();
        return;
      }
    }
    if (pending.length > 1 << 20) socket.destroy();
  });
}

export function connect(path: string): Promise<Socket> {
  return new Promise((resolve, reject) => {
    const socket = createConnection(path);
    socket.once("error", reject);
    socket.once("connect", () => resolve(socket));
  });
}
