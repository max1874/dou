import { createHash } from "node:crypto";
import { lstat, mkdir, readFile, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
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
  return { workspace, original, state, socket };
}

export function connect(path: string): Promise<Socket> {
  return new Promise((resolve, reject) => {
    const socket = createConnection(path);
    socket.once("error", reject);
    socket.once("connect", () => resolve(socket));
  });
}
