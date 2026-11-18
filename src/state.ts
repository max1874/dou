import { closeSync, fsyncSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Task, Turn } from "./agent.ts";

export class StateError extends Error {}

export type State = {
  version: 1;
  workspace: string;
  history: Turn[];
  afterID: number;
  nextID: number;
  tasks: Task[];
};

export function openState(directory: string, workspace: string) {
  const file = join(directory, "state.json");
  let state: State;
  try {
    state = JSON.parse(readFileSync(file, "utf8"));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    state = { version: 1, workspace, history: [], afterID: 0, nextID: 0, tasks: [] };
  }
  if (state.version !== 1 || state.workspace !== workspace) throw new Error("无法读取此工作区的 Dou 状态");
  for (const task of state.tasks) {
    task.citations ??= [];
    // Before the conversation ran tasks itself, every task was a background lookup and kept the router's brief.
    const old = task as Task & { brief?: string };
    task.prompt ||= old.brief ?? "";
    delete old.brief;
    task.background ??= true;
    task.delivered ??= true;
    task.changes ??= [];
    task.commit ??= "";
    if ((task.status as string) === "查阅中") task.status = "进行中";
  }
  return {
    value: state,
    save() {
      try {
        const temporary = file + ".tmp";
        const fd = openSync(temporary, "w", 0o600);
        try {
          writeFileSync(fd, JSON.stringify(state));
          fsyncSync(fd);
        } finally {
          closeSync(fd);
        }
        renameSync(temporary, file);
        const directoryFD = openSync(directory, "r");
        try {
          fsyncSync(directoryFD);
        } finally {
          closeSync(directoryFD);
        }
      } catch (error) {
        throw new StateError("Dou could not save workspace state.", { cause: error });
      }
    },
  };
}

export type Store = ReturnType<typeof openState>;
