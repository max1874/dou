import { fstatSync } from "node:fs";
import { rename, unlink } from "node:fs/promises";
import { createServer, type Server } from "node:net";
import { once } from "node:events";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { Agent, asking, ended, entrance, isSilentScheduled, lookingBack, looksBack } from "./agent.ts";
import type { Quote, Task } from "./agent.ts";
import { Bridge } from "./bridge.ts";
import { errorMessage, HarnessRegistry } from "./harness.ts";
import { createClaudeSdk } from "../packages/claude-sdk/index.ts";
import { createCodexSdk } from "../packages/codex-sdk/index.ts";
import { createDouSdk, parseExecMode, runExec } from "../packages/dou-sdk/index.ts";
import { createDshSdk } from "../packages/dsh-sdk/index.ts";
import { cited, isWorkspaceNotePath, Workspace } from "./workspace.ts";
import { openState, StateError } from "./state.ts";
import type { State } from "./state.ts";
import { consolidation, lookBack, pickedKinds, pickKinds, review } from "./consolidation.ts";
import { digest, gist, isSilentReply, jobText, jobTitle, latest, news, next, sameDay, scheduleNote, shown, sighting, standing, undone, watchedScript, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";
import { connect } from "./local.ts";
import type { Location } from "./local.ts";
import { Trace } from "./trace.ts";
import { Feishu, maxQuote, type Recalled } from "./feishu.ts";
import type { Message } from "./feishu.ts";
import { openApps } from "./apps.ts";
import { Images, type SavedFile } from "./images.ts";
import { changeRevision, dayOf, displayCommit, matchesHistory, Memory } from "./memory.ts";
import type { Said, SavedTurn } from "./memory.ts";
import { defaultPluginRoot, PluginHost } from "./plugins.ts";
import { mailPlugin } from "../plugins/mail/index.ts";
import { Push } from "./push.ts";
import { transcribeAudio } from "./transcribe.ts";

const changed = (task: Task) => task.changes.length
  ? "\n改动：" + [task.changes.join("、"), task.commit || (task.status === "已完成" ? "" : "未提交")].filter(Boolean).join(" · ") : "";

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
// surfacing only if they actually alert, fail, or ask or tell Max something (docs/schedule.md).
const isHiddenFromApps = (task: Task) =>
  isSilentScheduled(task) || (Boolean(task.origin?.startsWith("s-")) && !ended(task) && !task.thread?.length && /\bNO_ALERT\b/u.test(task.prompt));

// The origin of a task asked in an app. The apps see every task, so theirs need no delivery of their own.
const app = "app";
const maxNotices = 40;
// How a watched thing stands when its script has failed three times in a row.
const unseeing = "最近几次都没看成";
const recentDays = 14;
// A note Max would look something up in, not one Dou keeps for himself.
const isRecord = (path: string) => path !== scheduleNote && path !== "Me/关于我.md" && !/^Days\/|(?:^|\/)INDEX\.md$/u.test(path) && isWorkspaceNotePath(path);
const maxUnread = 99;
// What stands in the conversation for the user's message when Dou reports what it found wrong on its own.
const selfCheck = "（Dou 自检）";
const appScheduleEdit = "（在 app 里改了定时任务）";
const appTick = "（在 app 里勾了一件事）";

// The time of a job Max's list shows, with its tick: a reminder that is not paused has one.
const standingOf = (job: Job, record: State["schedule"][string] | undefined, now: number) =>
  job.action === "发" && !job.paused ? standing(job, record?.done ?? [], now) : undefined;

// What a finished job of Dou's found, in one line for the list: the words beside NO_ALERT, or the gist of what it said.
// Empty when it said nothing of how things stand.
function finding(task: Pick<Task, "status" | "result">) {
  if (task.status === "未完成") return "这次没做成";
  return clip(isSilentReply(task.result) ? /[（(](.+)[）)]/u.exec(task.result)?.[1] ?? "" : gist(task.result));
}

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
  background: false, events: [], undoable: false, retryable: false, took: null, images: [], files: [], links: [], quote: null, failure: null, waiting: null };

// Older tasks recorded a message of only pictures or files by its stand-in alone, with no words of Max’s.
const onlyAttachments = /^(?:（发了[^）\n]*）\n?)+$/u;
// A task, live or as memory keeps it.
const taskFields = (task: Task | SavedTurn["task"]) => ({
  task: task.id, prompt: task.prompt, words: task.words ?? (onlyAttachments.test(task.prompt) ? "" : undefined), status: task.status, text: "result" in task ? task.result : task.text,
  verbatim: Boolean(task.presented), citations: task.citations, changes: task.changes, commit: displayCommit(task.commit),
  background: task.background, thread: task.thread ?? [], undoable: Boolean(changeRevision(task)), images: task.images ?? [], quote: task.quote ?? null,
  files: appFiles(task.files), links: task.links ?? [], failure: task.failure ?? null,
});
const item = (task: Task) => ({
  ...blank, ...taskFields(task), id: "t" + task.id, kind: "task", at: task.at, entrance: entrance(task), topic: task.topic ?? null,
  steps: task.steps, events: task.waiting ? [...task.events, task.waiting] : task.events, waiting: task.waiting ?? null,
  took: task.took ?? null, endedAt: task.endedAt ?? null, retryable: retryable(task),
});
const clip = (text: string) => text.length > maxQuote ? text.slice(0, maxQuote) + "…" : text;

// A message of the conversation, as a reply quotes it: Max's words in an item or Dou's answer there, with the pictures it had.
// Dou's answer goes with what Max had said, unless a job asked it: a bare 好 says nothing of which 好 it was (2026-12-12).
type Shown = { id: string; kind: string; at: number; prompt: string; words?: string; text: string; images: string[]; quote: Quote | null;
  endedAt?: number | null; entrance: string | null };
function quoted(said: Shown, from: Quote["from"]): Recalled | undefined {
  const pictures = said.images.slice(said.quote?.images ?? 0);
  const words = said.words ?? said.prompt;
  const at = from === "user" ? said.at : said.endedAt ?? said.at;
  if (from === "user") return said.kind === "task" ? { quote: { id: said.id, from, text: clip(words), images: pictures.length, at }, images: pictures } : undefined;
  if (said.kind === "notice" || said.entrance === "schedule") return { quote: { id: said.id, from, text: clip(said.text), images: 0, at }, images: [] };
  return { quote: { id: said.id, from, text: clip(said.text), images: pictures.length, at, to: clip(words) }, images: pictures };
}
const noticeItem = ({ key, at, text, entrance = "schedule", topic }: State["notices"][number]) => ({
  ...blank, id: key, kind: "notice", at, text, entrance, topic: topic ?? null,
});
// Exchanges remembered before they recorded their entrance have none.
const archivedItem = (entry: Said & { id: string }) => ({
  ...blank, id: entry.notice ?? entry.id, kind: entry.notice ? "notice" : "task", at: entry.at, prompt: entry.notice ? "" : entry.prompt,
  text: entry.reply, entrance: entry.entrance ?? null, topic: entry.topic ?? null, citations: entry.citations ?? [],
  ...entry.task && taskFields(entry.task),
});

// How long, as Max says it: "8 分钟", "13 小时", "3 天".
function span(ms: number) {
  const minutes = Math.round(ms / 60_000);
  return minutes < 60 ? minutes + " 分钟" : minutes < 2880 ? Math.round(minutes / 60) + " 小时" : Math.round(minutes / 1440) + " 天";
}

// How late a scheduled job is sent, when it is late enough to say.
const late = (ms: number) => Math.round(ms / 60_000) < 5 ? "" : `（晚了 ${span(ms)}）`;

const scheduledPrompt = (job: Job, due: number, now: number, test = false) =>
  `定时任务${test ? "手动运行" : "到点了"}（${job.when}${test ? "" : late(now - due)}）：${jobText(job, due)}`;

// A job seen for the first time starts from now; a 看 job looks at once, so a script that does not work shows early.
const unseen = (job: Job) => ({ checked: job.action === "看" && !job.paused ? 0 : Date.now() });

// The first line with a given key owns its timing and pause state.
function jobsByKey(jobs: readonly Job[]) {
  const byKey = new Map<string, Job>();
  for (const job of jobs) if (!byKey.has(job.key)) byKey.set(job.key, job);
  return byKey;
}

// One look of a 看 job: its script, run by the Core's own Node in the workspace.
async function runWatch(job: Job, root: string, signal: AbortSignal): Promise<{ text: string; over: boolean; failure?: string }> {
  if (parseExecMode(process.env.DOU_EXEC) !== "auto") return { text: "", over: false, failure: "这台 Dou 不允许运行脚本" };
  const { path, args } = watchedScript(job.text)!;
  const command = [process.execPath, "./" + path, ...args].map(word => `'${word.replaceAll("'", "'\\''")}'`).join(" ");
  const { exitCode, timedOut, stdout, stderr } = await runExec({ command: "exec " + command, cwd: root, signal });
  if (timedOut) return { text: "", over: false, failure: "脚本 60 秒没有跑完" };
  if (exitCode !== 0) {
    const lines = stderr.split("\n").map(line => line.trim()).filter(Boolean);
    return { text: "", over: false, failure: (lines.find(line => /^(?:\w*Error\b|error:)/u.test(line)) ?? lines.at(-1) ?? `脚本退出码 ${exitCode}`).slice(0, 200) };
  }
  return sighting(stdout);
}

export async function prepareWorkspace(folder: string, name?: string, email?: string) {
  const workspace = await Workspace.open(folder);
  await workspace.prepareHistory(name, email);
}

// One Core serves a workspace: the one listening on `path`, over which nothing has talked since the terminal went (2026-12-08).
// It is taken before anything else opens: opening the bridge replaces the running Core's socket, and every task there loses
// `dou-tool`.
async function claim(path: string): Promise<Server> {
  const server = createServer(socket => socket.destroy());
  try {
    server.listen(path);
    await once(server, "listening");
    return server;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EADDRINUSE") throw error;
  }
  const answers = (at: string) => connect(at).then(socket => Boolean(socket.destroy()), (error: NodeJS.ErrnoException) => {
    if (error.code !== "ECONNREFUSED" && error.code !== "ENOENT") throw error;
    return false;
  });
  if (!await answers(path)) {
    // Left by a Core that was killed. It is moved aside and asked again before it goes: another Core starting now may have
    // cleared it already and be listening here.
    const aside = `${path}.${process.pid}`;
    const moved = await rename(path, aside).then(() => true, (error: NodeJS.ErrnoException) => {
      if (error.code !== "ENOENT") throw error;
      return false;
    });
    if (!moved || !await answers(aside)) {
      if (moved) await unlink(aside);
      return claim(path);
    }
    await rename(aside, path);
  }
  throw new Error("Dou 已在这个工作区运行。");
}

export async function serve(location: Location) {
  process.umask(0o077);
  const server = await claim(location.socket);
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
  harnesses.register(createDshSdk(), preferred === "dsh-sdk");
  harnesses.register(createClaudeSdk(), preferred === "claude-sdk");
  harnesses.register(createCodexSdk(), preferred === "codex-sdk");
  const harness = harnesses.default;
  const store = openState(location.state, location.original);
  let feishu: Feishu | undefined;
  // A new reminder can fall due before the next tick: it counts from when the Dou that fires jobs first sees it.
  workspace.onScheduleObserved = jobs => {
    if (!feishu) return;
    const fresh = [...jobsByKey(jobs).values()].filter(job => !store.value.schedule[job.key]);
    for (const job of fresh) store.value.schedule[job.key] = unseen(job);
    if (fresh.length) store.save();
  };
  const trace = new Trace(location.state);
  const images = new Images(location.state, join(homedir(), ".cache/dou/inbox"));
  const memory = new Memory(location.state);
  const push = new Push(location.state, {
    keyId: process.env.DOU_APNS_KEY_ID,
    teamId: process.env.DOU_APNS_TEAM_ID,
    keyP8: process.env.DOU_APNS_KEY_P8,
    keyFile: process.env.DOU_APNS_KEY_FILE,
    topic: process.env.DOU_APNS_TOPIC,
  });
  const plugins = new PluginHost(defaultPluginRoot(location.state), location.workspace, {
    stateDir: location.state,
    notify: (key, text) => {
      if (noticed(key)) return;
      // No entrance: a plugin is not the schedule, and the apps label the notice by nothing but its text.
      notify(key, text, "（插件提醒）", null);
    },
  });
  plugins.register(mailPlugin);
  await plugins.start();
  let apps: Awaited<ReturnType<typeof openApps>> | undefined;
  // A message by the ID the apps show its item under, from what Dou keeps, as an IM app finds the message a reply points at
  // (2026-12-13 Max: "应该像 im 程序一样，每个消息有 id"; the app had sent a copy of the words, and a 好 was taken for another).
  const recall = (id: string, from: Quote["from"]) => {
    const task = agent.list().find(task => "t" + task.id === id);
    const notice = store.value.notices.find(notice => notice.key === id);
    const entry = !task && !notice ? memory.find(id) : undefined;
    const said = task ? item(task) : notice ? noticeItem(notice) : entry && archivedItem(entry);
    const found = said && quoted(said, from);
    return found?.images.every(name => images.has(name)) ? found : undefined;
  };
  // On Feishu: an answer Dou sent there, or the message Max's task came from. One that brought files is fetched
  // from Feishu again, since a quote carries pictures alone.
  const recallFeishu = (message: string) => {
    const said = store.value.feishuSent[message];
    const task = said ? undefined : agent.list().find(task => answers(task, message));
    if (task?.files?.some(file => !file.source?.quoted)) return;
    return said ? recall(said, "dou") : task && recall("t" + task.id, "user");
  };
  const maxSent = 1000;
  const remember = (sent: string[], id: string) => {
    if (!sent.length) return;
    for (const message of sent) store.value.feishuSent[message] = id;
    const all = Object.entries(store.value.feishuSent);
    if (all.length > maxSent) store.value.feishuSent = Object.fromEntries(all.slice(-maxSent));
    store.save();
  };
  const unread = () => ({ count: store.value.unread.length, at: store.value.unread.at(-1) ?? 0 });
  const setUnread = (times: number[]) => {
    store.value.unread = times.slice(-maxUnread);
    store.save();
    apps?.publish("unread", unread());
    push.badge(store.value.unread.length);
  };
  // Dou said something in the conversation. Counted as the apps get it, not by when its task ended: that is up to 19 s
  // earlier, while the notes are committed, and what Max sees meanwhile would mark it read.
  const said = () => setUnread([...store.value.unread, Date.now()]);
  // A change just before a restart may not have reached the phones.
  push.badge(store.value.unread.length);
  const undoEvent = (entry: SavedTurn) => {
    const live = agent.list().find(t => t.id === entry.task.id);
    if (live) return { type: "item" as const, data: item(live) };
    return { type: "history-item" as const, data: archivedItem({ ...entry, id: "t" + entry.task.id }) };
  };
  const agent: Agent = new Agent(workspace, harnesses, bridge, binDir, store, trace, images, memory, {
    text: (task, text) => {
      // The very next item carries a complete literal presentation. A raw delta
      // would briefly show a different recipient before that item arrived.
      if (!task.presented && !isHiddenFromApps(task)) apps?.publish("text", { task: task.id, text });
    },
    // Said once where the message was asked; the apps show it under the task for as long as it lasts.
    waiting: task => {
      if (entrance(task) === "feishu") void feishu?.reply(task.origin!, `（${task.waiting}）`, "w-" + task.origin)
        .catch(error => console.error("Dou could not say on Feishu that it is waiting:", errorMessage(error)));
    },
    // Only what Max asked on Feishu goes to Feishu (Max, 2026-12-23: "不要每次回复都发送到飞书了，除非我就是通过飞书发的");
    // everything else is in the apps, and the phone is told of it.
    asked: (task, { text, said: told }) => {
      if (entrance(task) !== "feishu") {
        said();
        return void push.notify({ body: text, task: task.id });
      }
      // Dou is not typing while it waits.
      if (!told) feishu?.done(task.origin!);
      if (feishuOff) return;
      store.value.outbox.push({ key: `q-${task.id}-${task.thread!.length}`, text: `「${task.prompt.replace(/\s+/gu, " ").slice(0, 30)}」\n${text}` });
      store.save();
      flush();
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
    finished: task => {
      noteFinding(task);
      if (task.changes.includes(scheduleNote)) publishSchedule();
      if (entrance(task) === "feishu") answerAll();
      else deliver(task);
      void check();
    },
  }, fail, plugins);

  // A task not asked on Feishu is over: its item is in the apps already.
  const deliver = (task: Task) => {
    if (isSilentScheduled(task)) {
      // A monitor with nothing to report leaves the conversation; what it asked or told Max on the way stays.
      for (const [index, { from, text, at }] of (task.thread ?? []).entries()) {
        if (from === "dou" && !noticed(`q-${task.id}-${index}`)) keep({ key: `q-${task.id}-${index}`, at, text }, "（定时任务办事时说的）");
      }
    } else if (task.status !== "已停止") {
      said();
      // An answer in the conversation is one Max is waiting for; the phone is told of what he may not be.
      if (task.background || entrance(task) === "schedule") {
        const body = task.status === "未完成" ? (task.failure || task.result || "这件事没做完。") : (task.result || "做完了。");
        void push.notify({ body, task: task.id });
      }
    }
    agent.deliver([task]);
  };

  // Tasks asked on Feishu are answered there, whoever else is watching. An answer Feishu could not take yet is sent again
  // a minute later and after a restart, under the same key so it arrives once.
  // Whether Feishu turned the entrance down for good; until then a Feishu that could not be reached is tried every minute.
  let feishuOff = false;
  let opening: Promise<void> | undefined;
  const openFeishu = () => opening ??= Feishu.open(fromFeishu, () => store.value.feishu, recallFeishu).then(opened => {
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
      if (!feishu || !task.origin || entrance(task) !== "feishu" || task.delivered || !ended(task) || sending.has(task.id)) continue;
      sending.add(task.id);
      // A task Max stopped sends nothing: he stopped it by a word Dou answers, or by hand, and half a result after "stop"
      // contradicts that answer.
      const key = "r-" + task.origin;
      (task.status === "已停止" ? Promise.resolve({ refused: undefined, sent: [] }) : feishu.reply(task.origin, answer(task), key, task.presented))
        .then(({ refused, sent }) => {
          remember(sent, "t" + task.id);
          agent.deliver([task]);
          for (const id of [task.origin!, ...task.joined ?? []]) feishu?.done(id);
          if (refused) tell("x-" + key, `「${task.prompt.replace(/\s+/gu, " ").slice(0, 30)}」的回复飞书没有收下（${refused}），你在飞书里看不到它；完整的回复在 Dou app 里。`);
        }, error => console.error("Dou could not answer on Feishu yet:", errorMessage(error)))
        .catch(fail)
        .finally(() => sending.delete(task.id));
    }
  };

  // What a background task asked on Feishu asks or says, recorded before it is sent, goes out until Feishu has taken it.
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
          // It is no item of its own: a reply to it is quoted as Feishu returns it.
          ({ refused } = await destination.send(item.text, item.key));
        } catch (error) {
          console.error("Dou could not send a question to Feishu yet:", errorMessage(error));
          return;
        }
        store.value.outbox = store.value.outbox.filter(other => other.key !== item.key);
        store.save();
        if (refused) tell("x-" + item.key, `有一条消息飞书没有收下（${refused}）：${item.text.slice(0, 60)}`);
      }).catch(fail).finally(() => flushing.delete(item.key));
    }
  };
  const noticed = (key: string) => store.value.notices.some(notice => notice.key === key);
  const keep = (notice: State["notices"][number], prompt?: string) => {
    store.value.notices = [...store.value.notices, notice].slice(-maxNotices);
    agent.recordNotice(notice, prompt);
    apps?.publish("item", noticeItem(notice));
  };
  // A scheduled message, or one a plugin says, stands in the conversation, and the phone is told of it; a change Max made to
  // the schedule from an app is only kept.
  const notify = (key: string, text: string, prompt?: string, entrance?: "app" | null) => {
    const at = Date.now();
    // Counted in the save that keeps it, and told to the apps after it.
    if (entrance !== app) store.value.unread.push(at);
    keep({ key, at, text, ...entrance !== undefined ? { entrance } : {} }, prompt);
    if (entrance === app) return;
    setUnread(store.value.unread);
    void push.notify({ body: text });
  };
  // What Dou finds wrong on its own is said where its scheduled messages are, and kept in the conversation, so "what was
  // that about" has its context. A message Feishu refused for good used to count as delivered.
  const tell = (key: string, text: string) => notify(key, text, selfCheck);
  // A task waiting for Max's answer holds no changes.
  const quiet = () => !closing && agent.list().every(task => ended(task) || asking(task));
  // Dou checks on itself whenever it has nothing left to do. A file changed in the notes then is no task's work in progress:
  // no commit will take it, it reaches no other device and it cannot be undone. From 2026-11-23 to 11-26 three files sat like
  // that while each reply called them recorded, and only Max reading the chat found it. Each file is reported once.
  const check = async () => {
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
    return { sends: Boolean(feishu), errors, jobs: jobs.map(job => {
      const record = store.value.schedule[job.key];
      const stands = standingOf(job, record, now);
      const coming = job.paused ? undefined : undone(job, record?.done ?? [], now);
      const title = jobTitle(job, stands?.due ?? coming);
      return {
        key: job.key, line: job.line, when: job.when, action: job.action, name: job.name ? title : null, text: job.text, paused: job.paused,
        title, emoji: job.emoji ?? null,
        // A 看 job's text is a script; what Max reads is what it last told him.
        shown: job.action === "看" ? { ...shown(job, now), text: record?.told ?? "" } : shown(job, now),
        next: coming ?? null, fired: record?.fired ?? null, runs: record?.runs ?? [], stands: stands ?? null, found: record?.found ?? null,
      };
    }) };
  };
  // The job a scheduled task came from.
  const noteFinding = (task: Task) => {
    if (!task.origin?.startsWith("s-") || task.status === "已停止") return;
    const record = Object.entries(store.value.schedule).find(([key, { runs }]) =>
      runs?.some(({ due, test }) => task.origin === "s-" + digest(key + due + (test ? "test" : ""))))?.[1];
    if (!record) return;
    const text = finding(task);
    if (text) record.found = { at: Date.now(), text };
    else delete record.found;
    store.save();
    publishSchedule();
  };
  const publishSchedule = () => {
    if (apps) void scheduleData().then(data => apps?.publish("schedule", data), error => console.error("Dou could not read the schedule:", errorMessage(error)));
  };
  // What each of a job's latest runs said, newest first. A reminder said the job's words for that day. What a look told is found
  // by its key, and a task by the origin it was given, or once archived, which keeps no origin, by its words and the time.
  const runsOf = (job: Job) => {
    const runs = store.value.schedule[job.key]?.runs ?? [];
    const archived = [...new Set(runs.map(({ at }) => dayOf(at)))].flatMap(day => memory.entries(day));
    return runs.map(({ at, due, test, result }) => {
      if (job.action === "发") return { at, due, test, result, said: jobText(job, due) };
      if (job.action === "看") {
        const notice = "o-" + digest(job.key + at);
        const told = [...store.value.notices.map(noticeItem), ...archived.map(archivedItem)].find(cur => cur.id === notice);
        return { at, due, test, result, said: told?.text ?? "" };
      }
      const live = agent.list().find(task => task.origin === "s-" + digest(job.key + due + (test ? "test" : "")));
      const task = live ? isHiddenFromApps(live) ? undefined : item(live) : archived.map(archivedItem)
        .filter(cur => cur.prompt === scheduledPrompt(job, due, at, test) && Math.abs(cur.at - at) < 60_000)
        .sort((a, b) => Math.abs(a.at - at) - Math.abs(b.at - at))[0];
      if (live && !ended(live)) return { at, due, test, result: "running", said: "" };
      return { at, due, test, result: task?.status === "已停止" ? "stopped" : result, said: [task?.text, task?.failure].filter(Boolean).join("\n\n") };
    }).reverse();
  };
  // A job falls due: "发" is sent as written, "做" becomes a task in the conversation. Both are keyed by the job and the time,
  // so a check repeated after a crash adds nothing.
  // A test run from an app goes out the same way, marked, at once.
  const fire = (job: Job, due: number, now: number, test = false) => {
    if (job.action === "看") return void look(job, due, now, test);
    if (job.key === review.key) return void lookBackOn(job, due, now);
    const key = digest(job.key + due + (test ? "test" : ""));
    ran(job, due, now, test);
    if (job.action === "做") {
      const origin = "s-" + key;
      if (!agent.list().some(task => task.origin === origin)) {
        agent.send(scheduledPrompt(job, due, now, test), origin);
      }
    } else if (!noticed("o-" + key)) {
      const text = jobText(job, due) + (test ? "（手动运行）" : late(now - due));
      notify("o-" + key, text, `（定时任务${test ? "手动运行" : "到点"}：${job.when}）`);
    }
  };
  // Which kinds of thing yesterday are worth a look back, then a task for each (consolidation.ts).
  const lookBackOn = async (job: Job, due: number, now: number) => {
    ran(job, due, now);
    const stopping = new AbortController();
    looks.set(job.key, stopping);
    try {
      const yesterday = trace.tasks({});
      if (!harness.ask || !yesterday.length) return;
      const { text } = await harness.ask(AbortSignal.any([stopping.signal, AbortSignal.timeout(180_000)]), pickKinds,
        `<howto>\n${(await workspace.howtos()).join("\n") || "none yet"}\n</howto>\n<yesterday>\n${yesterday.join("\n")}\n</yesterday>\n<two_weeks>\n${trace.tasks({ words: "" }).slice(-400).join("\n")}\n</two_weeks>`);
      for (const kind of closing ? [] : pickedKinds(text)) {
        agent.send(`定时任务到点了（${job.when}）：${lookBack(kind, trace.updated)}`, lookingBack + digest(job.key + due + kind.name));
      }
    } catch (error) {
      if (!closing) console.error("Dou could not look back on yesterday:", errorMessage(error));
    } finally {
      looks.delete(job.key);
    }
  };
  // A 看 job runs its script, with no model call, and Max hears of it only when a line of what it says is new. One
  // whose script cannot look says so once, at the third failure in a row. Returns why this look failed.
  const looks = new Map<string, AbortController>();
  const look = async (job: Job, due: number, now: number, test = false): Promise<string | undefined> => {
    if (looks.has(job.key)) return;
    const stopping = new AbortController();
    looks.set(job.key, stopping);
    ran(job, due, now, test);
    try {
      const { text, over, failure } = await runWatch(job, workspace.root, stopping.signal);
      // It may have been paused or deleted while the script ran.
      const current = (await workspace.schedule()).jobs.find(({ key }) => key === job.key);
      const record = store.value.schedule[job.key];
      if (closing || !record || !current || current.paused && !test) return;
      const fresh = failure === undefined && news(text, record.told);
      const run = record.runs?.findLast(run => run.at === now);
      if (run) run.result = failure !== undefined ? "failed" : fresh ? "told" : "same";
      record.failures = failure === undefined ? 0 : (record.failures ?? 0) + 1;
      if (over) record.over = true;
      if (fresh) {
        record.told = text;
        notify("o-" + digest(job.key + now), text, `（定时任务「${job.name}」${over ? "等到了，不再看了" : "看到了新情况"}）`);
      } else if (record.failures === 3) {
        notify("o-" + digest(job.key + now), `「${job.name}」连续 3 次没看成：${failure}。还会接着试。`, `（定时任务「${job.name}」出错）`);
      }
      // A look that prints nothing says nothing of how things stand: at night a script keeps quiet.
      if (failure === undefined && record.found?.text === unseeing) delete record.found;
      const stands = failure !== undefined ? record.failures >= 3 ? unseeing : "" : gist(text);
      if (stands && (fresh || clip(stands) !== record.found?.text)) record.found = { at: now, text: clip(stands) };
      store.save();
      if (record.over) await end(job);
      return failure;
    } catch (error) {
      if (closing) return;
      if (error instanceof StateError) return void fail(error);
      console.error("Dou could not finish a look:", errorMessage(error));
      return errorMessage(error);
    } finally {
      looks.delete(job.key);
      publishSchedule();
    }
  };
  // A job that is over leaves the note; if the note cannot be changed now, the next check tries again.
  const end = (job: Job) => workspace.changeJob(job.key, "end").then(() => { delete store.value.schedule[job.key]; })
    .catch(error => console.error("Dou could not take a finished job out of the schedule:", errorMessage(error)));
  // Its last time has passed. Max hears of it only when it never told him anything: a wait that saw nothing, or a time already
  // gone when it was written.
  const expire = async (job: Job) => {
    const record = store.value.schedule[job.key]!;
    const heard = record.over || job.paused || record.done?.length || (job.action === "看" ? record.told : record.fired);
    record.over = true;
    if (!heard) {
      const name = `「${clip(job.name ?? job.text)}」`;
      const why = job.action !== "看" ? `写的时间（${job.when}）已经过了，没有执行，这一条拿掉了。`
        : (record.failures ?? 0) >= 3 ? "到期了，最后几次都没看成。" : "到期了，一直没等到。";
      notify("o-" + digest(job.key + "end" + Date.now()), name + why, `（定时任务${name}到期，已经拿掉）`);
    }
    store.save();
    await end(job);
    publishSchedule();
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
    if (noticed(key)) return;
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
      const current = jobsByKey([...jobs, consolidation, review]);
      const ready: { job: Job; due: number }[] = [];
      const missed: { job: Job; due: number }[] = [];
      let since = now;
      for (const job of current.values()) {
        const record = records[job.key] ??= unseen(job);
        const due = job.paused || record.over ? undefined : latest(job, record.checked, now);
        // What Max ticked off is not said, and no other time of a thing that is done.
        const ticked = record.done?.find(done => done.due === due);
        if (ticked) ticked.held = true;
        if (due === undefined || ticked || job.once && record.done?.length) {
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
      // A job with no time left leaves the note, once no task is at work that may be writing there or be the job itself. A
      // reminder stays through the day it was said or ticked off, so Max can tick it, or take that back.
      for (const job of current.values()) {
        const record = records[job.key]!;
        const today = job.action === "发" && (sameDay(record.fired, now) || record.done?.some(({ at }) => sameDay(at, now)));
        if (quiet() && !looks.has(job.key) && !today && (record.over || job.once && record.done?.length ||
          next(job, now) === undefined && latest(job, record.checked, now) === undefined)) await expire(job);
      }
      // A line the program cannot read is reported once, rather than left to be found by a reminder that never comes.
      const problem = errors.join("\n");
      if (problem && problem !== unreadable) {
        notify("e-" + digest(problem + now), `有 ${errors.length} 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。`);
      }
      unreadable = problem;
      store.save();
      // The apps hear of jobs that fired, of the note edited by hand and of a new day.
      const shape = JSON.stringify([jobs.map(job => [job.key, job.paused, job.line, job.emoji, job.name]), errors, dayOf(now)]);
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
  const takeFeishu = async ({ id, text, images: pictures, files = [], recalled, quote, unread, said, offline, owner }: Message) => {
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
      command([text.trim(), away].filter(Boolean).join("\n\n"), reply, Boolean(owner && !offline), id,
        [...recalled?.images ?? [], ...savedPictures], recalled?.quote ?? quote, savedFiles, said);
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      reply(errorMessage(error));
    }
  };
  let fatal: unknown;
  let closing = false;
  // What Max said, from any entrance; `origin` is the Feishu message it came in, a scheduled job's key, or the app. Dou has no
  // commands (AGENTS.md): every line is said to Dou.
  function command(line: string, reply: (text: string) => void, owner: boolean, origin?: string, pictures: string[] = [], quote?: Quote, files: SavedFile[] = [], at?: number) {
    const task = agent.send(line, origin, pictures, quote, undefined, files, owner, at);
    // A message starts at once beside what is running; only with every background slot taken does it wait, maybe long.
    if (task.status === "排队中" && agent.crowded) reply("（手上的事都还在做，这条等其中一件做完就接着说）");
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
    server.close();
    clearInterval(retry);
    for (const stopping of looks.values()) stopping.abort();
    feishu?.close();
    apps?.close();
    bridge.close();
    void plugins.close();
    stop();
  };
  process.once("SIGTERM", shutdown);
  process.once("SIGINT", shutdown);
  // The Mac's supervisor holds a pipe on stdin for as long as the Core should live. In a container stdin is /dev/null and
  // ends at once, which stopped every message there (2026-12-14), so only that pipe counts.
  if (fstatSync(0).isFIFO()) {
    process.stdin.once("end", shutdown);
    process.stdin.resume();
  }
  try {
    if (process.env.DOU_HTTP) apps = await openApps(process.env.DOU_HTTP, process.env.DOU_RELAY, process.env.DOU_LAN, location.state, {
      snapshot: () => ({
        feishu: Boolean(feishu),
        model: harness.name,
        topics: agent.topics(),
        unread: unread(),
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
      // A reply names the message it quotes, and goes with that message's words and pictures (leading its own) as Dou keeps them.
      message: async (text, pictures, files, topic, quoting) => {
        const recalled = quoting && recall(quoting.id, quoting.from);
        if (quoting && !recalled) throw new Error("引用的消息已经不在了");
        const [saved, kept] = await Promise.all([Promise.all(pictures.map(bytes => images.save(bytes))),
          Promise.all(files.map(file => images.saveFile(file.name, file.data)))]);
        return { task: agent.send(text.trim(), app, [...recalled?.images ?? [], ...saved], recalled?.quote, topic, kept, true).id };
      },
      image: async name => ({ url: await images.shown(name) }),
      pushRegister: (token, env, device) => push.register(token, env, device),
      pushForget: device => push.forget(device),
      transcribe: audio => transcribeAudio(audio),
      stop: id => ({ ok: agent.stop(id) }),
      answer: async (id, text) => ({ ok: await agent.answer(id, text) }),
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
          if (!feishu) throw new Error("飞书没连上，定时任务现在跑不了");
          const now = Date.now();
          if (job.action === "看") {
            const failure = await look(job, now, now, true);
            if (failure !== undefined) throw new Error(`没看成：${failure}`);
          } else fire(job, now, now, true);
          store.save();
        } else {
          const { events } = await workspace.changeJob(key, action);
          for (const event of events) notify("a-" + digest(event + Date.now()), event, appScheduleEdit, app);
          store.save();
        }
        publishSchedule();
        return { ok: true };
      },
      tick: async (key, due, done) => {
        const job = (await workspace.schedule()).jobs.find(job => job.key === key);
        if (!job) throw new Error("这个定时任务已经不在了");
        const now = Date.now(), record = store.value.schedule[key] ??= unseen(job);
        // The list may be a day old, or the job paused or made a day to mark since: only what stands there now can be ticked.
        const stands = job.emoji ? undefined : standingOf(job, record, now);
        if (stands?.due !== due) {
          publishSchedule();
          throw new Error("这一条刚变了，再点一次");
        }
        if (stands.done !== done) {
          const taken = record.done?.find(done => done.due === due);
          const others = (record.done ?? []).filter(done => done.due !== due && (done.due > record.checked || sameDay(done.at, now)));
          record.done = done ? [...others, { due, at: now }] : others;
          // Its time came while it was ticked, so it was not said: taken back, it is, in the save that takes it back.
          if (taken?.held) fire(job, due, now);
          agent.recordNotice({ key: "d-" + digest(key + now), at: now, text: `${done ? "做完了" : "又标回没做"} · ${jobTitle(job, due)}（${when(due, now)}）`, entrance: app }, appTick, true);
          store.save();
        }
        publishSchedule();
        return { ok: true };
      },
      schedule: scheduleData,
      read: at => {
        const left = store.value.unread.filter(time => time > at);
        if (left.length < store.value.unread.length) setUnread(left);
        return { ok: true };
      },
      runs: async key => {
        const job = (await workspace.schedule()).jobs.find(job => job.key === key);
        return { runs: job ? runsOf(job) : [] };
      },
      recent: async () => {
        const said = [...memory.days().slice(0, recentDays).flatMap(day => memory.entries(day)).flatMap(({ at, task }) => task ? [{ asked: at, at, task }] : []),
          // Written when the task ended, which may be long after it was asked for.
          ...agent.list().filter(task => !looksBack(task)).map(task => ({ asked: task.at, at: task.endedAt ?? task.at, task }))];
        const tasks = [...new Map(said.map(entry => [entry.task.id, entry])).values()].sort((a, b) => b.at - a.at);
        const changes = tasks.flatMap(({ at, task }) => {
          const revision = changeRevision(task);
          return revision ? task.changes.filter(isRecord).map(path => ({ path, revision, at })) : [];
        });
        const pictures = tasks.toSorted((a, b) => b.asked - a.asked).flatMap(({ task }) => (task.images ?? []).slice(task.quote?.images ?? 0));
        return { notes: await workspace.written(changes, 6), images: [...new Set(pictures)].filter(name => images.has(name)).slice(0, 8) };
      },
      note: (path, source) => workspace.note(path, source),
      notes: async query => ({ notes: await workspace.search(query) }),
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
    // One that ended just before Dou stopped, while its notes were being committed, was told to nobody.
    for (const task of agent.list()) if (ended(task) && !task.delivered && entrance(task) !== "feishu") deliver(task);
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
