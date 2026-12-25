import { closeSync, fsyncSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Task, Turn } from "./agent.ts";

export class StateError extends Error {}

export type Topic = {
  id: string;
  name: string;
  icon: string;
  instructions: string;
  createdAt: number;
};

// `result` is what a look of a 看 job came to: something new for Max, nothing new, or no look at all.
export type ScheduleRun = { at: number; due: number; test?: boolean; result?: "told" | "same" | "failed" };

export type State = {
  version: 1;
  workspace: string;
  history: Turn[];
  nextID: number;
  tasks: Task[];
  // Persistent topic channels on the same Dou (e.g. "mail"); absent/undefined means the main Dou thread.
  topics: Topic[];
  // Per scheduled job: when the schedule was last checked for it, when it last fired, and its latest runs (a test run is
  // marked) for the apps' run history, and that it is over while its line is still to be taken out of the note. A 看 job also
  // keeps what it last told Max and how many looks in a row failed. `done` holds the times Max ticked off in an app, `found` how
  // things stood when a job of Dou's last looked, in one line.
  schedule: Record<string, { checked: number; fired?: number; runs?: ScheduleRun[]; told?: string; failures?: number; over?: true;
    done?: { due: number; at: number; held?: true }[]; found?: { at: number; text: string } }>;
  // What background tasks asked on Feishu ask or say, recorded before it is sent, until Feishu has taken it.
  outbox: { key: string; text: string }[];
  // The latest scheduled messages, and changes made to the schedule from an app, kept for the apps' conversation view.
  notices: { key: string; at: number; text: string; entrance?: "app" | null; topic?: string }[];
  // When Dou said each thing Max has not seen in any app yet, oldest first: the number on the apps' icons.
  unread: number[];
  // The changed, uncommitted files Dou last found with nothing running, so each is reported once.
  stranded: string[];
  // The last Feishu message Dou took; after a time offline, what Max said after it is read from the chat.
  feishu?: string;
  // Dou's own latest Feishu messages, each by the ID of the item in the conversation it said, so a reply to one is to that.
  feishuSent: Record<string, string>;
};

export function openState(directory: string, workspace: string) {
  const file = join(directory, "state.json");
  let state: State;
  try {
    state = JSON.parse(readFileSync(file, "utf8"));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    state = { version: 1, workspace, history: [], nextID: 0, tasks: [], topics: [], schedule: {}, outbox: [], notices: [], unread: [], stranded: [], feishuSent: {} };
  }
  if (state.version !== 1 || state.workspace !== workspace) throw new Error("无法读取此工作区的 Dou 状态");
  // Set by a "/new" that started the conversation over; Dou no longer has one.
  delete (state as State & { afterID?: number }).afterID;
  state.topics ??= [];
  state.schedule ??= {};
  state.outbox ??= [];
  state.notices ??= [];
  state.unread ??= [];
  state.stranded ??= [];
  state.feishuSent ??= {};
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
