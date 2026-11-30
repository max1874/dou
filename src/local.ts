import { createHash } from "node:crypto";
import { lstat, mkdir, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { createConnection } from "node:net";
import type { Socket } from "node:net";

export async function location(directory: string, base = process.env.DOU_STATE_DIR || join(homedir(), ".local/state/dou")) {
  const workspace = await realpath(directory);
  const key = createHash("sha256").update(workspace).digest("hex").slice(0, 20);
  const launcher = join(homedir(), ".config/dou", key, "start-host");
  const state = join(base, key);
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
  return { workspace, state, socket, launcher };
}

export type Location = Awaited<ReturnType<typeof location>>;

export type Command = { line: string; after?: number | null } | { interrupt: number } | { received: number };
export type Output = { type: "snapshot" | "text" | "result"; text: string; receipt?: number; presentation?: number };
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
