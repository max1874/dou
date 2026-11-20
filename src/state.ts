import { closeSync, fsyncSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Task, Turn } from "./agent.ts";

export class StateError extends Error {}

export type State = {
  version: 1;
  workspace: string;
  history: Turn[];
  nextID: number;
  tasks: Task[];
  // Per scheduled job: when the schedule was last checked for it, when it last fired, and its latest runs (a test run is
  // marked) for the apps' run history.
  schedule: Record<string, { checked: number; fired?: number; runs?: { at: number; due: number; test?: boolean }[] }>;
  // Scheduled messages recorded before they are sent, until Feishu has taken them.
  outbox: { key: string; text: string }[];
  // The latest scheduled messages, and changes made to the schedule from an app, kept for the apps' conversation view.
  notices: { key: string; at: number; text: string; entrance?: "app" }[];
};

export function openState(directory: string, workspace: string) {
  const file = join(directory, "state.json");
  let state: State;
  try {
    state = JSON.parse(readFileSync(file, "utf8"));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    state = { version: 1, workspace, history: [], nextID: 0, tasks: [], schedule: {}, outbox: [], notices: [] };
  }
  if (state.version !== 1 || state.workspace !== workspace) throw new Error("无法读取此工作区的 Dou 状态");
  // Set by a "/new" that started the conversation over; Dou no longer has one.
  delete (state as State & { afterID?: number }).afterID;
  state.schedule ??= {};
  state.outbox ??= [];
  state.notices ??= [];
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
    task.at ??= 0;
    task.steps ??= [];
    task.events ??= [];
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
