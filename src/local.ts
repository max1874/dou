import { createHash, randomUUID } from "node:crypto";
import { constants } from "node:fs";
import { link, lstat, mkdir, open, readdir, realpath, stat, unlink, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { basename, dirname, isAbsolute, join } from "node:path";
import { createConnection } from "node:net";
import type { Socket } from "node:net";

export function workspaceState(workspace: string, base = process.env.DOU_STATE_DIR || join(homedir(), ".local/state/dou")) {
  const key = createHash("sha256").update(workspace).digest("hex").slice(0, 20);
  return join(base, key);
}

export type NotebookIdentity = { volume: string; inode: string; birth: string };
export type FolderStat = { dev: bigint; ino: bigint; birthtimeNs: bigint };
export type Location = { workspace: string; original: string; root: FolderStat; state: string; socket: string; launcher: string };
type Binding = { original: string; path: string; identity: NotebookIdentity };
type Identify = (workspace: string, info: FolderStat) => Promise<NotebookIdentity>;
const wrongFolder = "这个位置的文件夹和原来的笔记不一致。请放回原文件夹，或在主 Mac 的 Dou 中选择要接回的笔记。";

async function bindingAt(file: string): Promise<Binding | undefined> {
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK).catch(error => {
    if (error.code !== "ENOENT") throw error;
  });
  if (!handle) return;
  try {
    const info = await handle.stat();
    if (info.isFile() && info.size < 65536) {
      const value = JSON.parse(await handle.readFile("utf8"));
      if (isAbsolute(value.original) && isAbsolute(value.path) && ["volume", "inode", "birth"].every(
        k => typeof value.identity?.[k] === "string" && value.identity[k].length > 0)) return value;
    }
  } catch { /* Keep an unreadable binding for the owner to recover. */ }
  finally { await handle.close(); }
  throw new Error("无法读取原笔记文件夹的记录，请在主 Mac 的 Dou 中核对。");
}

export async function location(directory: string, identify: Identify, expectedState?: string, enroll = false): Promise<Location> {
  // The original selection names the private history, lock and credentials for the lifetime of this Dou.
  const original = expectedState ? directory : await realpath(directory);
  const state = expectedState ?? workspaceState(original);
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
  const file = join(state, "notebook.json");
  const binding = await bindingAt(file);
  const origin = binding?.original ?? original;
  if (workspaceState(origin, base) !== state || binding && original !== origin && original !== binding.path) throw new Error(wrongFolder);
  const path = binding?.path ?? original;
  const workspace = await realpath(path).catch(() => { throw new Error("找不到原笔记文件夹。请接回原磁盘，或在主 Mac 的 Dou 中选择笔记。"); });
  if (workspace !== path) throw new Error(wrongFolder);
  const root = await stat(workspace, { bigint: true });
  if (!root.isDirectory()) throw new Error(wrongFolder);
  const identity = await identify(workspace, root);
  if (binding) {
    if (identity.volume !== binding.identity.volume || identity.inode !== binding.identity.inode || identity.birth !== binding.identity.birth) throw new Error(wrongFolder);
  } else {
    // An older installation can have pairings or durable history even before its first state.json save.
    if ((await readdir(state)).some(name => !["host.lock", "host.log", "notebook.json"].includes(name) && !name.startsWith(".notebook-"))) {
      throw new Error("这份旧版 Dou 尚未记录原笔记的位置，请在主 Mac 的 Dou 中确认笔记文件夹。");
    }
    if (enroll) {
      const temp = join(state, ".notebook-" + randomUUID());
      await writeFile(temp, JSON.stringify({ original: origin, path: workspace, identity }), { mode: 0o600, flag: "wx" });
      try { await link(temp, file); }
      catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
        return await location(directory, identify, expectedState);
      } finally { await unlink(temp); }
    }
  }
  return { workspace, original: origin, root, state, socket, launcher };
}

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
