import { lstat, unlink } from "node:fs/promises";
import { createServer } from "node:net";
import type { Socket } from "node:net";
import { once } from "node:events";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { Agent, ended, entrance, isSilentScheduled } from "./agent.ts";
import type { Quote, Task } from "./agent.ts";
import { Bridge } from "./bridge.ts";
import { errorMessage, HarnessRegistry } from "./harness.ts";
import { createClaudeSdk } from "../packages/claude-sdk/index.ts";
import { createCodexSdk } from "../packages/codex-sdk/index.ts";
import { createDouSdk } from "../packages/dou-sdk/index.ts";
import { cited, Workspace } from "./workspace.ts";
import { openState, StateError } from "./state.ts";
import type { State } from "./state.ts";
import { digest, jobText, latest, next, scheduleNote, shown, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";
import { connect, receive, write } from "./local.ts";
import type { Command, Event, Location } from "./local.ts";
import { Trace } from "./trace.ts";
import { Feishu } from "./feishu.ts";
import type { Message } from "./feishu.ts";
import { openApps } from "./apps.ts";
import { Images, type SavedFile } from "./images.ts";
import { changeRevision, dayOf, displayCommit, matchesHistory, Memory } from "./memory.ts";
import type { Said, SavedTurn } from "./memory.ts";
import { defaultPluginRoot, PluginHost } from "./plugins.ts";
import { mailPlugin } from "../plugins/mail/index.ts";

const changed = (task: Task) => task.changes.length
  ? "\n改动：" + [task.changes.join("、"), task.commit || (task.status === "已完成" ? "" : "未提交")].filter(Boolean).join(" · ") : "";

function taskResult(task: Task) {
  return `Dou #${task.id} · ${task.status}\n${[task.result, task.failure].filter(Boolean).join("\n")}` + cited(task.citations) + linked(task) + changed(task) +
    (task.sources.length ? "\n实际读取：" + task.sources.join(" → ") : "");
}

// The end of a reply the user watched being written: its text is already on screen.
function replyEnd(task: Task) {
  const outcome = task.status === "已停止" ? "\n已中断。" : task.status === "未完成" ? "\n" + (task.failure ?? task.result) : "";
  return outcome + cited(task.citations) + linked(task) + changed(task) + "\n";
}

// A Feishu answer is the whole reply in one message: nobody watched it being written.
function answer(task: Task) {
  // A failure says itself after whatever was written; an older one kept its reason as the text.
  const reply = task.status === "未完成" && task.failure ? [task.result, task.failure].filter(Boolean).join("\n\n")
    : task.status === "已完成" || task.presented ? task.result : "这件事没有完成：" + task.result;
  return reply + cited(task.citations) + linked(task, true) + changed(task);
}

// Retry is available only when the original words describe the whole task and it had no effects.
const retryable = (task: Task) => task.status === "未完成" && !task.pluginReply && !task.changes.length && !task.effects?.length &&
  !task.images?.length && !task.files?.length && !task.quote && entrance(task) !== "schedule";
// Whether a task answers this Feishu message: the one it began with, or one said before Dou had done anything.
const answers = (task: Task, id: string) => task.origin === id || Boolean(task.joined?.includes(id));

// Silent-monitor scheduled jobs stay out of app feeds while running and when they return NO_ALERT,
// surfacing only if they actually alert or fail (docs/schedule.md).
const isHiddenFromApps = (task: Task) =>
  isSilentScheduled(task) || (Boolean(task.origin?.startsWith("s-")) && !ended(task) && /\bNO_ALERT\b/u.test(task.prompt));

// The origin of a task asked in an app. The apps see every task, so theirs need no delivery of their own.
const app = "app";
const maxNotices = 40;
// What stands in the conversation for the user's message when Dou reports what it found wrong on its own.
const selfCheck = "（Dou 自检）";
const appScheduleEdit = "（在 app 里改了定时任务）";

// The web pages an answer cites, one line each like a note's source line. Feishu gets one line of site names linked to the
// pages, as the apps show them: addresses carry hundreds of characters of tracking parameters and titles run long.
const linked = (task: Task, markdown = false) => {
  const links = task.links ?? [];
  if (!markdown) return links.map(({ url, title }) => `\n网页 ${title === url ? url : `${title} ${url}`}`).join("");
  return links.length ? "\n网页：" + links.map(({ url }) =>
    `[${new URL(url).hostname.replace(/^www\./u, "")}](${url.replace(/[()]/gu, encodeURIComponent)})`).join(" · ") : "";
};

// One entry of the conversation as the apps show it (docs/apps.md). A presented text is shown as written, not as Markdown.
const appFiles = (files?: Pick<SavedFile, "name" | "size" | "source">[]) => (files ?? []).filter(file => !file.source?.quoted)
  .map(({ name, size }) => ({ name, size }));
const blank = { task: null, prompt: "", status: "已完成", verbatim: false, topic: null, steps: [], citations: [], changes: [], commit: "",
  background: false, events: [], undoable: false, retryable: false, took: null, images: [], files: [], links: [], quote: null, failure: null };

// Older tasks recorded a message of only pictures or files by its stand-in alone, with no words of Max’s.
const onlyAttachments = /^(?:（发了[^）\n]*）\n?)+$/u;
// A task, live or as memory keeps it.
const taskFields = (task: Task | SavedTurn["task"]) => ({
  task: task.id, prompt: task.prompt, words: task.words ?? (onlyAttachments.test(task.prompt) ? "" : undefined), status: task.status, text: "result" in task ? task.result : task.text,
  verbatim: Boolean(task.presented), citations: task.citations, changes: task.changes, commit: displayCommit(task.commit),
  background: task.background, undoable: Boolean(changeRevision(task)), images: task.images ?? [], quote: task.quote ?? null,
  files: appFiles(task.files), links: task.links ?? [], failure: task.failure ?? null,
});
const item = (task: Task) => ({
  ...blank, ...taskFields(task), id: "t" + task.id, kind: "task", at: task.at, entrance: entrance(task), topic: task.topic ?? null,
  steps: task.steps, events: task.waiting ? [...task.events, task.waiting] : task.events, took: task.took ?? null, retryable: retryable(task),
});
const noticeItem = ({ key, at, text, entrance = "schedule", topic }: State["notices"][number]) => ({
  ...blank, id: key, kind: "notice", at, text, entrance, topic: topic ?? null,
});
// Exchanges remembered before they recorded their entrance have none.
const archivedItem = (entry: Said & { id: string }) => ({
  ...blank, id: entry.notice ?? entry.id, kind: entry.notice ? "notice" : "task", at: entry.at, prompt: entry.notice ? "" : entry.prompt,
  text: entry.reply, entrance: entry.entrance ?? null, topic: entry.topic ?? null, citations: entry.citations ?? [],
  ...entry.task && taskFields(entry.task),
});

function taskList(list: readonly Task[]) {
  return list.map(task => {
    let status: string = task.status;
    if (task.status === "排队中") return `Dou #${task.id} · 排队中 · ${task.prompt}`;
    if (task.status === "进行中") {
      if (task.background) status += " · 后台";
      if (task.attempts > 1) status += " · 重启后继续";
      if (task.step) status += ` · 第 ${task.step} 步`;
      if (task.sources.length) status += " · 已读 " + task.sources.at(-1);
    }
    return `Dou #${task.id} · ${status} · ${task.prompt}`;
  }).join("\n");
}

// How long, as Max says it: "8 分钟", "13 小时", "3 天".
function span(ms: number) {
  const minutes = Math.round(ms / 60_000);
  return minutes < 60 ? minutes + " 分钟" : minutes < 2880 ? Math.round(minutes / 60) + " 小时" : Math.round(minutes / 1440) + " 天";
}

// How late a scheduled job is sent, when it is late enough to say.
const late = (ms: number) => Math.round(ms / 60_000) < 5 ? "" : `（晚了 ${span(ms)}）`;

const scheduledPrompt = (job: Job, due: number, now: number, test = false) =>
  `定时任务${test ? "手动运行" : "到点了"}（${job.when}${test ? "" : late(now - due)}）：${jobText(job, due)}`;

// The first line with a given key owns its timing and pause state.
function jobsByKey(jobs: readonly Job[]) {
  const byKey = new Map<string, Job>();
  for (const job of jobs) if (!byKey.has(job.key)) byKey.set(job.key, job);
  return byKey;
}

export async function prepareWorkspace(folder: string, name?: string, email?: string) {
  const workspace = await Workspace.open(folder);
  await workspace.prepareHistory(name, email);
}

export async function serve(location: Location) {
  const workspace = await Workspace.open(location.workspace);
  const bridge = await Bridge.open(location.state);
  const binDir = fileURLToPath(new URL("../bin", import.meta.url));
  const preferred = (process.env.DOU_HARNESS ?? "dou-sdk").trim();
  const harnesses = new HarnessRegistry(createDouSdk({
    baseUrl: process.env.DOU_BASE_URL,
    model: process.env.DOU_MODEL,
    apiKey: process.env.DOU_API_KEY,
    protectedFiles: ["agents.md", "claude.md"],
    skillDirs: [
      join(homedir(), ".agents/skills"),
      join(homedir(), ".claude/skills"),
      join(location.workspace, ".agents/skills"),
    ],
  }));
  harnesses.register(createClaudeSdk(), preferred === "claude-sdk");
  harnesses.register(createCodexSdk(), preferred === "codex-sdk");
  const harness = harnesses.default;
  const store = openState(location.state, location.original);
  let feishu: Feishu | undefined;
  // A new reminder can fall due before the next tick: it counts from when the Dou that fires jobs first sees it.
  workspace.onScheduleObserved = jobs => {
    if (!feishu) return;
    const fresh = [...jobsByKey(jobs).keys()].filter(key => !store.value.schedule[key]);
    for (const key of fresh) store.value.schedule[key] = { checked: Date.now() };
    if (fresh.length) store.save();
  };
  const trace = new Trace(location.state);
  const images = new Images(location.state, join(homedir(), ".cache/dou/inbox"));
  const memory = new Memory(location.state);
  const plugins = new PluginHost(defaultPluginRoot(location.state), location.workspace, {
    stateDir: location.state,
    hasTopic: id => store.value.topics.some(topic => topic.id === id),
    notify: (topic, key, text) => {
      if (store.value.notices.some(notice => notice.key === key) || store.value.outbox.some(item => item.key === key)) return;
      // No entrance: a plugin is not the schedule, and the apps label the notice by nothing but its text.
      notify(key, text, "（插件提醒）", null, topic);
      store.save();
      flush();
    },
  });
  plugins.register(mailPlugin);
  await plugins.start();
  const clients = new Set<Socket>();
  // Whether the conversation's output stopped mid-line, so a command's reply starts on a line of its own.
  let midLine = false;
  const broadcast = (event: Event) => {
    if (event.type === "text") midLine = !event.text.endsWith("\n");
    for (const client of clients) write(client, event);
  };
  const idle = () => { if (!agent.busy) broadcast({ type: "idle" }); };
  let apps: Awaited<ReturnType<typeof openApps>> | undefined;
  const undoEvent = (entry: SavedTurn) => {
    const live = agent.list().find(t => t.id === entry.task.id);
    if (live) return { type: "item" as const, data: item(live) };
    return { type: "history-item" as const, data: archivedItem({ ...entry, id: "t" + entry.task.id }) };
  };
  const agent: Agent = new Agent(workspace, harnesses, bridge, binDir, store, trace, images, memory, {
    text: (task, text) => {
      if (!task.background) broadcast({ type: "text", text });
      // The very next item carries a complete literal presentation. A raw delta
      // would briefly show a different recipient before that item arrived.
      if (!task.presented && !isHiddenFromApps(task)) apps?.publish("text", { task: task.id, text });
    },
    step: (task, { name, subject }) => {
      if (!task.background) broadcast({ type: "text", text: (midLine ? "\n" : "") + `  · ${[name, subject].filter(Boolean).join(" ")}\n` });
    },
    // Said once where the message was asked; the apps show it under the task for as long as it lasts.
    waiting: task => {
      if (!task.background) broadcast({ type: "text", text: (midLine ? "\n" : "") + `  · ${task.waiting}\n` });
      if (entrance(task) === "feishu") void feishu?.reply(task.origin!, `（${task.waiting}）`, "w-" + task.origin)
        .catch(error => console.error("Dou could not say on Feishu that it is waiting:", errorMessage(error)));
    },
    changed: task => {
      if (isSilentScheduled(task)) apps?.publish("remove", { id: "t" + task.id });
      else if (!isHiddenFromApps(task)) apps?.publish("item", item(task));
    },
    undone: entry => {
      const event = undoEvent(entry);
      apps?.publish(event.type, event.data);
      if (entry.task.changes.includes(scheduleNote)) publishSchedule();
    },
    started: task => {
      broadcast({ type: "busy", id: task.id });
      broadcast({ type: "text", text: "Dou › " });
    },
    moved: task => {
      broadcast({ type: "text", text: `\nDou #${task.id} · 转到后台继续，做完告诉你。\n` });
      idle();
    },
    finished: task => {
      if (task.background) broadcast({ type: "result", text: taskResult(task) });
      else broadcast({ type: "text", text: replyEnd(task) });
      if (task.changes.includes(scheduleNote)) publishSchedule();
      if (task.origin === app) agent.deliver([task]);
      else if (task.origin) answerAll();
      else if (clients.size) agent.deliver([task]);
      idle();
      void check();
    },
  }, fail, plugins);

  // Tasks asked on Feishu are answered there, whoever else is watching. An answer Feishu could not take yet is sent again
  // a minute later and after a restart, under the same key so it arrives once.
  // Whether Feishu turned the entrance down for good; until then a Feishu that could not be reached is tried every minute.
  let feishuOff = false;
  let opening: Promise<void> | undefined;
  const openFeishu = () => opening ??= Feishu.open(fromFeishu, () => store.value.feishu).then(opened => {
    if (closing) return opened?.close();
    feishu = opened;
    feishuOff = !opened;
    answerAll();
    void tick();
  }, error => console.error("Dou could not reach Feishu, trying again in a minute:", errorMessage(error)))
    .finally(() => { opening = undefined; });
  const sending = new Set<number>();
  const answerAll = () => {
    for (const task of agent.list()) {
      if (!feishu || !task.origin || task.origin === app || task.delivered || !ended(task) || sending.has(task.id)) continue;
      sending.add(task.id);
      // Scheduled work answers no message: its result starts one. A task Max stopped sends nothing: he stopped it by a word
      // Dou answers, or by hand, and half a result after "stop" contradicts that answer.
      const key = "r-" + task.origin;
      const silent = isSilentScheduled(task);
      (task.status === "已停止" || silent ? Promise.resolve()
        : task.origin.startsWith("s-") ? feishu.send(answer(task), key, task.presented) : feishu.reply(task.origin, answer(task), key, task.presented))
        .then(refused => {
          agent.deliver([task]);
          for (const id of [task.origin!, ...task.joined ?? []]) feishu?.done(id);
          if (refused) tell("x-" + key, `「${task.prompt.replace(/\s+/gu, " ").slice(0, 30)}」的回复飞书没有收下（${refused}），你在飞书里看不到它；完整的回复在 Dou app 里。`);
        }, error => console.error("Dou could not answer on Feishu yet:", errorMessage(error)))
        .catch(fail)
        .finally(() => sending.delete(task.id));
    }
  };

  // Scheduled messages, recorded before they are sent, go out until Feishu has taken each one.
  const flushing = new Set<string>();
  let delivery = Promise.resolve();
  const flush = () => {
    const destination = feishu;
    if (!destination || closing) return;
    for (const item of store.value.outbox) {
      if (flushing.has(item.key)) continue;
      flushing.add(item.key);
      delivery = delivery.then(async () => {
        if (closing) return;
        let refused: string | undefined;
        try {
          refused = await destination.send(item.text, item.key);
        } catch (error) {
          console.error("Dou could not send a scheduled message yet:", errorMessage(error));
          return;
        }
        store.value.outbox = store.value.outbox.filter(other => other.key !== item.key);
        store.save();
        if (refused && !item.key.startsWith("x-")) tell("x-" + item.key, `有一条消息飞书没有收下（${refused}）：${item.text.slice(0, 60)}`);
      }).catch(fail).finally(() => flushing.delete(item.key));
    }
  };
  // A scheduled message, or one a plugin says in a channel, is recorded for sending and kept for the apps' view of the
  // conversation; a change made to the schedule from an app is only kept.
  const notify = (key: string, text: string, prompt?: string, entrance?: "app" | null, topic?: string) => {
    const notice = { key, at: Date.now(), text, ...entrance !== undefined ? { entrance } : {}, ...topic ? { topic } : {} };
    if (!entrance && !feishuOff) store.value.outbox.push({ key, text });
    store.value.notices = [...store.value.notices, notice].slice(-maxNotices);
    agent.recordNotice(notice, prompt);
    apps?.publish("item", noticeItem(notice));
  };
  // What Dou finds wrong on its own is said where its scheduled messages go, on Feishu and in the apps, and kept in the
  // conversation, so "what was that about" has its context. A message Feishu refused for good used to count as delivered.
  const tell = (key: string, text: string) => {
    notify(key, text, selfCheck);
    flush();
  };
  // Dou checks on itself whenever it has nothing left to do. A file changed in the notes then is no task's work in progress:
  // no commit will take it, it reaches no other device and it cannot be undone. From 2026-11-23 to 11-26 three files sat like
  // that while each reply called them recorded, and only Max reading the chat found it. Each file is reported once.
  const check = async () => {
    const quiet = () => !closing && agent.list().every(ended);
    if (!quiet()) return;
    try {
      const paths = await workspace.stranded();
      if (!quiet()) return;
      const known = store.value.stranded;
      store.value.stranded = paths;
      if (paths.some(path => !known.includes(path))) {
        tell("k-" + digest(paths.join("\n") + Date.now()), `自检发现笔记里有 ${paths.length} 个文件改过但没有提交：` +
          `${paths.slice(0, 6).join("、")}${paths.length > 6 ? " 等" : ""}。现在没有事在做，不是写到一半；这些改动还没同步到别的设备，也撤销不了。要留下就说一声，我来提交。`);
      } else if (paths.length !== known.length) store.save();
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      console.error("Dou could not check the notes for uncommitted changes:", errorMessage(error));
    }
  };
  // The schedule as the apps show it, sent to them whenever it may have changed.
  const scheduleData = async () => {
    const { jobs, errors } = await workspace.schedule();
    const now = Date.now();
    return { sends: Boolean(feishu), errors, jobs: jobs.map(job => ({
      key: job.key, line: job.line, when: job.when, action: job.action, name: job.name ?? null, text: job.text, paused: job.paused,
      shown: shown(job, now),
      next: job.paused ? null : next(job, now) ?? null, fired: store.value.schedule[job.key]?.fired ?? null,
      runs: store.value.schedule[job.key]?.runs ?? [],
    })) };
  };
  const publishSchedule = () => {
    if (apps) void scheduleData().then(data => apps?.publish("schedule", data), error => console.error("Dou could not read the schedule:", errorMessage(error)));
  };
  // A job falls due: "发" is sent as written, "做" becomes a task in the conversation. Both are keyed by the job and the time,
  // so a check repeated after a crash adds nothing.
  // A test run from an app goes out the same way, marked, at once.
  const fire = (job: Job, due: number, now: number, test = false) => {
    const key = digest(job.key + due + (test ? "test" : ""));
    ran(job, due, now, test);
    if (job.action === "做") {
      const origin = "s-" + key;
      if (!agent.list().some(task => task.origin === origin)) {
        agent.send(scheduledPrompt(job, due, now, test), origin);
      }
    } else if (!store.value.outbox.some(item => item.key === "o-" + key)) {
      const text = jobText(job, due) + (test ? "（手动运行）" : late(now - due));
      notify("o-" + key, text, `（定时任务${test ? "手动运行" : "到点"}：${job.when}）`);
    }
  };
  const ran = (job: Job, due: number, now: number, test = false) => {
    const record = store.value.schedule[job.key] ??= { checked: now };
    if (!test) {
      record.checked = now;
      record.fired = due;
    }
    record.runs = [...record.runs ?? [], { at: now, due, ...test ? { test } : {} }].slice(-10);
  };
  // Reminders that fell due while Dou was stopped go out as one message that says how long it was away, rather than one
  // message each in the same second (2026-11-29: six after the Mac mini was off for 43 hours, "都这都啥乱七八糟的").
  const sendMissed = (missed: { job: Job; due: number }[], now: number, since: number) => {
    for (const { job, due } of missed) ran(job, due, now);
    const key = "o-" + digest(missed.map(({ job, due }) => job.key + due).join("\n"));
    if (store.value.outbox.some(item => item.key === key)) return;
    const text = `Dou 停了 ${span(now - since)}，这期间到点的提醒：\n\n` +
      missed.sort((a, b) => a.due - b.due).map(({ job, due }) => `- ${when(due, now)} · ${jobText(job, due)}`).join("\n");
    notify(key, text, "（定时任务到点：停机期间）");
  };
  // Once a minute, on the Dou that is on Feishu, after bringing in the notes: each job sends what fell due since it was last
  // checked. A job seen for the first time starts from now, and after a gap only its latest missed time is sent, marked late.
  let ticking = false;
  let unreadable = "";
  let seen = "";
  const tick = async () => {
    if (!feishu || ticking || closing) return;
    ticking = true;
    try {
      await workspace.pull();
      const { jobs, errors } = await workspace.schedule();
      const now = Date.now();
      const records = store.value.schedule;
      const current = jobsByKey(jobs);
      const ready: { job: Job; due: number }[] = [];
      const missed: { job: Job; due: number }[] = [];
      let since = now;
      for (const job of current.values()) {
        const record = records[job.key] ??= { checked: now };
        const due = job.paused ? undefined : latest(job, record.checked, now);
        if (due === undefined) {
          record.checked = now;
          continue;
        }
        if (job.action === "发" && late(now - due)) {
          missed.push({ job, due });
          since = Math.min(since, record.checked);
        } else {
          ready.push({ job, due });
        }
      }
      try {
        if (missed.length === 1) ready.push(missed[0]!);
        else if (missed.length) sendMissed(missed, now, since);
      } catch (error) {
        if (error instanceof StateError) throw error;
        console.error("Dou could not send the missed reminders:", errorMessage(error));
      }
      for (const { job, due } of ready.sort((a, b) => a.due - b.due)) {
        try {
          fire(job, due, now);
        } catch (error) {
          if (error instanceof StateError) throw error;
          console.error("Dou could not run a scheduled job:", errorMessage(error));
        }
      }
      for (const key of Object.keys(records)) if (!current.has(key)) delete records[key];
      // A line the program cannot read is reported once, rather than left to be found by a reminder that never comes.
      const problem = errors.join("\n");
      if (problem && problem !== unreadable) {
        notify("e-" + digest(problem + now), `有 ${errors.length} 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。`);
      }
      unreadable = problem;
      store.save();
      // The apps hear of jobs that fired and of the note edited by hand.
      const shape = JSON.stringify([jobs.map(job => [job.key, job.paused, job.line]), errors]);
      if (ready.length || missed.length || shape !== seen) publishSchedule();
      seen = shape;
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      console.error("Dou could not check the schedule:", errorMessage(error));
    } finally {
      ticking = false;
      // A queued delivery is already durable even when today's schedule note cannot be read.
      if (!closing) flush();
    }
  };
  const retry = setInterval(() => {
    if (!feishu && !feishuOff) void openFeishu();
    answerAll();
    void tick();
  }, 60_000);
  const fromFeishu = async (message: Message) => {
    await takeFeishu(message);
    if (closing) return;
    store.value.feishu = message.id;
    store.save();
  };
  const takeFeishu = async ({ id, text, images: pictures, files = [], quote, unread, said, offline, owner }: Message) => {
    // A message Feishu delivers again after a restart is already a task.
    if (agent.list().some(task => answers(task, id))) return;
    // A command's reply ends the message; a queued task's notice does not, its answer will.
    const reply = (text: string) => void feishu?.reply(id, text, "c-" + id)
      .then(() => { if (!agent.list().some(task => answers(task, id) && !ended(task))) feishu?.done(id); })
      .catch(error => console.error("Dou could not reply on Feishu:", errorMessage(error)));
    if (unread) return reply(unread);
    if (!text.trim() && !pictures.length && !files.length) return reply("这条里没有文字、图片或文件。");
    feishu?.react(id);
    try {
      const savedPictures = await Promise.all(pictures.map(bytes => images.save(bytes)));
      const savedFiles = await Promise.all(files.map(async file => ({ ...await images.saveFile(file.name, file.data), source: file.source })));
      // Read from the chat after Dou was offline: when it was said is part of it (11-29: a 09:39 photo was noted as 20:47).
      const away = offline && said && `（这条是 ${when(said)} 发的，Dou 那时不在线）`;
      command([text.trim(), away].filter(Boolean).join("\n\n"), reply, Boolean(owner && !offline), id, savedPictures, quote, savedFiles, said);
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      reply(errorMessage(error));
    }
  };
  let fatal: unknown;
  let closing = false;
  const server = createServer(socket => {
    clients.add(socket);
    socket.on("error", () => {});
    socket.on("close", () => clients.delete(socket));
    // What happened while no terminal was connected: tasks under way, and every ended task the user has not seen.
    const list = agent.list();
    const current = agent.current;
    const unseen = list.filter(task => !task.delivered && !task.origin && ended(task));
    write(socket, { type: "snapshot", text: taskList(list.filter(task => !ended(task))) });
    for (const task of unseen) write(socket, { type: "snapshot", text: taskResult(task) });
    // A state file that cannot be saved stops the service; any other error is the client's to see.
    const guard = (work: () => void) => {
      try {
        work();
      } catch (error) {
        if (error instanceof StateError) return fail(error);
        write(socket, { type: "text", text: errorMessage(error) + "\n" });
        if (!agent.busy) write(socket, { type: "idle" });
      }
    };
    guard(() => agent.deliver(unseen));
    if (current) {
      write(socket, { type: "busy", id: current.id });
      write(socket, { type: "text", text: `Dou #${current.id} › ${current.result}` });
    } else if (!agent.busy) write(socket, { type: "idle" });
    receive(socket, data => {
      const input = data as Command | null;
      if (!input || typeof input !== "object") return socket.destroy();
      if ("interrupt" in input) {
        if (!Number.isSafeInteger(input.interrupt)) return socket.destroy();
        return guard(() => agent.interrupt(input.interrupt));
      }
      if (typeof input.line !== "string") return socket.destroy();
      guard(() => command(input.line.trim(), text => {
        write(socket, { type: "text", text: (agent.busy && midLine ? "\n" : "") + text + "\n" });
        if (!agent.busy) write(socket, { type: "idle" });
      }, true));
    });
  });

  // What Max said, from any entrance; `origin` is the Feishu message it came in, a scheduled job's key, or the app. Dou has no
  // commands (AGENTS.md): every line is said to Dou.
  function command(line: string, reply: (text: string) => void, owner: boolean, origin?: string, pictures: string[] = [], quote?: Quote, files: SavedFile[] = [], at?: number) {
    const task = agent.send(line, origin, pictures, quote, undefined, files, owner, at);
    // A message normally waits only for what Dou is saying now; with both background slots taken the wait can be long.
    if (task.status === "排队中" && agent.crowded) reply("（手上两件事还在做，这条等其中一件做完就接着说）");
  }

  let stop!: () => void;
  const stopped = new Promise<void>(resolve => { stop = resolve; });
  function fail(error: unknown) {
    fatal = error;
    shutdown();
  }
  const shutdown = () => {
    if (closing) return;
    closing = true;
    for (const client of clients) client.destroy();
    server.close();
    clearInterval(retry);
    feishu?.close();
    apps?.close();
    bridge.close();
    void plugins.close();
    stop();
  };
  try {
    const info = await lstat(location.socket);
    if (!info.isSocket()) throw new Error("Dou 的连接路径被占用。");
    try {
      const existing = await connect(location.socket);
      existing.destroy();
      throw new Error("Dou 已在这个工作区运行。");
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;
      if (code === "ECONNREFUSED") await unlink(location.socket);
      else if (code !== "ENOENT") throw error;
    }
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
  process.umask(0o077);
  process.once("SIGTERM", shutdown);
  process.once("SIGINT", shutdown);
  process.stdin.once("end", shutdown);
  process.stdin.resume();
  try {
    server.listen(location.socket);
    await once(server, "listening");
    if (process.env.DOU_HTTP) apps = await openApps(process.env.DOU_HTTP, process.env.DOU_RELAY, process.env.DOU_LAN, location.state, {
      snapshot: () => ({
        feishu: Boolean(feishu),
        model: harness.name,
        topics: agent.topics(),
        items: [...agent.list().filter(task => !isHiddenFromApps(task)).map(item), ...store.value.notices.map(noticeItem)].sort((left, right) => left.at - right.at),
      }),
      history: ({ before, q, day, topic, limit = 40 }) => {
        const tasks = agent.list().filter(task => !isHiddenFromApps(task));
        const live = [
          ...tasks.map(item),
          ...store.value.notices.map(noticeItem),
        ];
        const liveIds = new Set(live.map(cur => cur.id));
        const archived = memory.entries(day).map(archivedItem).filter(entry => !liveIds.has(entry.id));
        const daySet = new Set<string>(memory.days());
        for (const cur of live) if (cur.at > 0) daySet.add(dayOf(cur.at));
        const days = [...daySet].sort().reverse();
        const words = (q ?? "").trim().toLowerCase().split(/\s+/u).filter(Boolean);
        let merged = [...archived, ...live]
          .filter(cur => !day || (cur.at > 0 && dayOf(cur.at) === day))
          .filter(cur => topic === undefined ? true : (topic === "" ? cur.topic === null : cur.topic === topic))
          .filter(cur => matchesHistory(words, cur.prompt, cur.text, cur.files, cur.citations))
          .sort((left, right) => left.at - right.at);
        const total = merged.length;
        // The page ends at the same moment as the earliest item the app has, so another item from that millisecond is not
        // skipped; the apps drop the one they already show by its ID.
        if (before !== undefined) merged = merged.filter(cur => cur.at <= before);
        const hasMore = merged.length > limit;
        const page = hasMore ? merged.slice(-limit) : merged;
        return { items: page, hasMore, days, total };
      },
      // A message answers with the task it became, whose progress follows as events.
      message: async (text, pictures, files, topic) => {
        const [saved, kept] = await Promise.all([Promise.all(pictures.map(bytes => images.save(bytes))),
          Promise.all(files.map(file => images.saveFile(file.name, file.data)))]);
        return { task: agent.send(text.trim(), app, saved, undefined, topic, kept, true).id };
      },
      image: async name => ({ url: await images.url(name) }),
      stop: id => ({ ok: agent.stop(id) }),
      retry: id => {
        const task = agent.list().find(task => task.id === id);
        if (!task || !retryable(task)) throw new Error("这件事不能重试。");
        return { task: agent.send(task.prompt, app, [], undefined, task.topic).id };
      },
      undo: async id => ({ ok: true, item: undoEvent(await agent.undo(id)).data }),
      // Pausing, resuming and deleting change the job's line and commit it; the conversation hears of it as an event, and the
      // agent's memory too, so a later message about the job has its context.
      job: async (key, action) => {
        if (action === "run") {
          const job = (await workspace.schedule()).jobs.find(job => job.key === key);
          if (!job) throw new Error("这个定时任务已经不在了");
          if (!feishu) throw new Error("飞书没开，发不出去");
          const now = Date.now();
          fire(job, now, now, true);
          store.save();
          flush();
        } else {
          const { events } = await workspace.changeJob(key, action);
          for (const event of events) notify("a-" + digest(event + Date.now()), event, appScheduleEdit, app);
          store.save();
        }
        publishSchedule();
        return { ok: true };
      },
      schedule: scheduleData,
      note: (path, source) => workspace.note(path, source),
      topics: {
        list: () => agent.topics(),
        create: input => {
          const topic = agent.createTopic(input);
          apps?.publish("topics", { topics: agent.topics() });
          return topic;
        },
        update: (id, patch) => {
          const topic = agent.updateTopic(id, patch);
          apps?.publish("topics", { topics: agent.topics() });
          return topic;
        },
        remove: id => {
          const ok = agent.deleteTopic(id);
          if (ok) apps?.publish("topics", { topics: agent.topics() });
          return ok;
        },
      },
      plugins: {
        list: () => plugins.list(),
        handle: (method, pathname, query, body, requireLocal) => plugins.handleRoute(method, pathname, query, body, requireLocal),
      },
    }, fail);
    await agent.resume();
    await openFeishu();
    void check();
    await stopped;
  } finally {
    shutdown();
    await agent.close();
    process.stdin.pause();
    process.stdin.off("end", shutdown);
    process.off("SIGTERM", shutdown);
    process.off("SIGINT", shutdown);
  }
  if (fatal) throw fatal;
}
