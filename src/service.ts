import { lstat, unlink } from "node:fs/promises";
import { createServer } from "node:net";
import type { Socket } from "node:net";
import { once } from "node:events";
import { Agent } from "./agent.ts";
import type { Quote, Task } from "./agent.ts";
import { errorMessage, Model } from "./model.ts";
import { cited, Workspace } from "./workspace.ts";
import { openState, StateError } from "./state.ts";
import type { State } from "./state.ts";
import { digest, latest, next, scheduleNote, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";
import { connect, receive, write } from "./local.ts";
import type { Command, Event, Location } from "./local.ts";
import { Trace } from "./trace.ts";
import type { Entry } from "./trace.ts";
import { Feishu } from "./feishu.ts";
import type { Message } from "./feishu.ts";
import { openApps } from "./apps.ts";
import { Images } from "./images.ts";

const changed = (task: Task) => task.changes.length
  ? "\n改动：" + [task.changes.join("、"), task.commit || (task.status === "已完成" ? "" : "未提交")].filter(Boolean).join(" · ") : "";

function taskResult(task: Task) {
  return `Dou #${task.id} · ${task.status}\n${task.result}` + cited(task.citations) + linked(task) + changed(task) +
    (task.sources.length ? "\n实际读取：" + task.sources.join(" → ") : "");
}

// The end of a reply the user watched being written: its text is already on screen.
function replyEnd(task: Task) {
  const outcome = task.status === "已完成" ? "" : task.status === "已停止" ? "\n已中断。" : "\n这轮没有完成：" + task.result;
  return outcome + cited(task.citations) + linked(task) + changed(task) + "\n";
}

// A Feishu answer is the whole reply in one message: nobody watched it being written.
function answer(task: Task) {
  const reply = task.status === "已完成" ? task.result
    : task.status === "已停止" ? "已中断。" + (task.result ? "中断前说到：\n" + task.result : "")
    : "这件事没有完成：" + task.result;
  return reply + cited(task.citations) + linked(task, true) + changed(task);
}

const ended = (task: Task) => task.status !== "进行中" && task.status !== "排队中";

// The origin of a task asked in an app. The apps see every task, so theirs need no delivery of their own.
const app = "app";
const maxNotices = 20;

// The web pages an answer cites, one line each like a note's source line. Feishu gets one line of site names linked to the
// pages, as the apps show them: addresses carry hundreds of characters of tracking parameters and titles run long.
const linked = (task: Task, markdown = false) => {
  const links = task.links ?? [];
  if (!markdown) return links.map(({ url, title }) => `\n网页 ${title === url ? url : `${title} ${url}`}`).join("");
  return links.length ? "\n网页：" + links.map(({ url }) =>
    `[${new URL(url).hostname.replace(/^www\./u, "")}](${url.replace(/[()]/gu, encodeURIComponent)})`).join(" · ") : "";
};

// One entry of the conversation as the apps show it (docs/apps.md).

const item = (task: Task) => ({
  id: "t" + task.id, task: task.id, kind: "task", at: task.at, prompt: task.prompt, status: task.status, text: task.result,
  entrance: !task.origin ? "terminal" : task.origin === app ? "app" : task.origin.startsWith("s-") ? "schedule" : "feishu",
  steps: task.steps, citations: task.citations, changes: task.changes, commit: task.commit, background: task.background,
  events: task.events, undoable: Boolean(task.revision) && ended(task), took: task.took ?? null, images: task.images ?? [],
  links: task.links ?? [], quote: task.quote ?? null,
});
const noticeItem = ({ key, at, text, entrance = "schedule" }: State["notices"][number]) => ({
  id: key, task: null, kind: "notice", at, prompt: "", status: "已完成", text, entrance,
  steps: [], citations: [], changes: [], commit: "", background: false, events: [], undoable: false, took: null, images: [],
  links: [], quote: null,
});

function taskList(list: readonly Task[]) {
  return list.map(task => {
    let status: string = task.status;
    if (task.status === "排队中") return `Dou #${task.id} · 排队中 · ${task.prompt}`;
    if (task.status === "进行中") {
      if (!task.background) status += " · 在对话里";
      if (task.attempts > 1) status += " · 重启后继续";
      if (task.step) status += ` · 第 ${task.step} 步`;
      if (task.sources.length) status += " · 已读 " + task.sources.at(-1);
    }
    return `Dou #${task.id} · ${status} · ${task.prompt}`;
  }).join("\n");
}

const seconds = (ms: number) => (ms / 1000).toFixed(1) + "s";

// How late a scheduled job is sent, when it is late enough to say.
function late(ms: number) {
  const minutes = Math.round(ms / 60_000);
  if (minutes < 5) return "";
  return `（晚了 ${minutes < 60 ? minutes + " 分钟" : minutes < 2880 ? Math.round(minutes / 60) + " 小时" : Math.round(minutes / 1440) + " 天"}）`;
}

function scheduleText({ jobs, errors }: { jobs: Job[]; errors: string[] }, records: State["schedule"], sends: boolean) {
  const now = Date.now();
  const lines = jobs.map(job => {
    const upcoming = job.paused ? "已停" : (time => time ? "下次 " + when(time, now) : "以后不会再到点")(next(job, now));
    const fired = records[job.key]?.fired;
    return `· ${job.when} · ${job.action}：${job.text}\n  ${upcoming}${fired ? " · 上次 " + when(fired, now) : ""}`;
  });
  return [lines.join("\n") || `${scheduleNote} 里还没有定时任务。`,
    errors.length ? "这几行看不懂，不会发：\n" + errors.join("\n") : "",
    sends ? "" : "这台 Dou 不发定时任务，由连着飞书的那台发。"].filter(Boolean).join("\n\n");
}

// One line per step, timed from the start of the task, so where the time went is visible at a glance.
function traceText(task: Task | undefined, entries: Entry[]) {
  if (!task || !entries.length) return task ? `任务 #${task.id} 没有记录。` : "没有这个任务。";
  const begin = Date.parse(entries[0]!.time);
  const tokens = (entry: Entry, key: string) => Number((entry.usage as Record<string, unknown> | undefined)?.[key] ?? 0);
  const models = entries.filter(entry => entry.kind === "model");
  const lines = entries.map(entry => {
    const at = ("+" + seconds(Date.parse(entry.time) - begin)).padStart(8);
    switch (entry.kind) {
      case "start": return `${at}  开始${Number(entry.attempt) > 1 ? `（第 ${entry.attempt} 次）` : ""} · ${(entry.messages as unknown[]).length} 条消息`;
      case "model": {
        const calls = (entry.calls as { function: { name: string } }[]).map(call => call.function.name);
        return `${at}  模型 ${seconds(Number(entry.ms))} · 输入 ${tokens(entry, "prompt_tokens")} 输出 ${tokens(entry, "completion_tokens")} → ${calls.join(", ") || "回答"}`;
      }
      case "tool": return `${at}  ${entry.name} ${Number(entry.ms)}ms${entry.error ? " · 失败：" + entry.error : ""}`;
      case "background": return `${at}  转到后台（${entry.reason === "auto" ? "自动" : "手动"}）`;
      case "pull": return `${at}  没拉到最新笔记：${entry.error}`;
      default: return `${at}  结束 · ${entry.status}`;
    }
  });
  const total = models.reduce((sum, entry) => sum + tokens(entry, "prompt_tokens"), 0);
  const output = models.reduce((sum, entry) => sum + tokens(entry, "completion_tokens"), 0);
  return `Dou #${task.id} · ${task.status} · ${task.prompt}\n模型 ${models.length} 次 · 工具 ${entries.filter(entry => entry.kind === "tool").length} 次 · ` +
    `输入 ${total} 输出 ${output} token\n` + lines.join("\n");
}

export async function serve(location: Location) {
  const workspace = await Workspace.open(location.workspace);
  const model = new Model(process.env.DOU_BASE_URL, process.env.DOU_MODEL, process.env.DOU_API_KEY);
  const store = openState(location.state, location.workspace);
  const trace = new Trace(location.state);
  // Tasks from before tasks recorded when they arrived take the time their trace started, while the trace is kept.
  for (const task of store.value.tasks) if (!task.at) task.at = Date.parse(trace.read(task.id)[0]?.time ?? "") || 0;
  const images = new Images(location.state);
  const clients = new Set<Socket>();
  // Whether the conversation's output stopped mid-line, so a command's reply starts on a line of its own.
  let midLine = false;
  const broadcast = (event: Event) => {
    if (event.type === "text") midLine = !event.text.endsWith("\n");
    for (const client of clients) write(client, event);
  };
  const idle = () => { if (!agent.busy) broadcast({ type: "idle" }); };
  let apps: Awaited<ReturnType<typeof openApps>> | undefined;
  const agent: Agent = new Agent(workspace, model, store, trace, images, {
    text: (task, text) => {
      if (!task.background) broadcast({ type: "text", text });
      apps?.publish("text", { task: task.id, text });
    },
    step: (task, { name, subject }) => {
      if (!task.background) broadcast({ type: "text", text: (midLine ? "\n" : "") + `  · ${[name, subject].filter(Boolean).join(" ")}\n` });
    },
    changed: task => apps?.publish("item", item(task)),
    started: task => {
      broadcast({ type: "busy", id: task.id });
      broadcast({ type: "text", text: "Dou › " });
    },
    moved: task => {
      broadcast({ type: "text", text: `\nDou #${task.id} · 转到后台继续，做完告诉你。\n` });
      idle();
    },
    finished: task => {
      broadcast(task.background ? { type: "result", text: taskResult(task) } : { type: "text", text: replyEnd(task) });
      if (task.changes.includes(scheduleNote)) publishSchedule();
      if (task.origin === app) agent.deliver([task]);
      else if (task.origin) answerAll();
      else if (clients.size) agent.deliver([task]);
      idle();
    },
  }, fail);

  // Tasks asked on Feishu are answered there, whoever else is watching. An answer Feishu could not take yet is sent again
  // a minute later and after a restart, under the same key so it arrives once.
  let feishu: Feishu | undefined;
  // Whether Feishu turned the entrance down for good; until then a Feishu that could not be reached is tried every minute.
  let feishuOff = false;
  let opening: Promise<void> | undefined;
  const openFeishu = () => opening ??= Feishu.open(fromFeishu).then(opened => {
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
      // Scheduled work answers no message: its result starts one.
      const key = "r-" + task.origin;
      (task.origin.startsWith("s-") ? feishu.send(answer(task), key) : feishu.reply(task.origin, answer(task), key))
        .then(() => {
          agent.deliver([task]);
          feishu?.done(task.origin!);
        }, error => console.error("Dou could not answer on Feishu yet:", errorMessage(error)))
        .catch(fail)
        .finally(() => sending.delete(task.id));
    }
  };

  // Scheduled messages, recorded before they are sent, go out until Feishu has taken each one.
  const flushing = new Set<string>();
  const flush = () => {
    for (const item of store.value.outbox) {
      if (!feishu || flushing.has(item.key)) continue;
      flushing.add(item.key);
      feishu.send(item.text, item.key)
        .then(() => {
          store.value.outbox = store.value.outbox.filter(other => other.key !== item.key);
          store.save();
        }, error => console.error("Dou could not send a scheduled message yet:", errorMessage(error)))
        .catch(fail)
        .finally(() => flushing.delete(item.key));
    }
  };
  // A scheduled message is recorded for sending and kept for the apps' view of the conversation; a change made to the
  // schedule from an app is only kept.
  const notify = (key: string, text: string, entrance?: "app") => {
    const notice = { key, at: Date.now(), text, ...entrance ? { entrance } : {} };
    if (!entrance) store.value.outbox.push({ key, text });
    store.value.notices = [...store.value.notices, notice].slice(-maxNotices);
    apps?.publish("item", noticeItem(notice));
  };
  // The schedule as the apps show it, sent to them whenever it may have changed.
  const scheduleData = async () => {
    const { jobs, errors } = await workspace.schedule();
    const now = Date.now();
    return { sends: Boolean(feishu), errors, jobs: jobs.map(job => ({
      key: job.key, line: job.line, when: job.when, action: job.action, text: job.text, paused: job.paused,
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
    const key = digest(job.key + due + (test ? "test" : "")), lateness = test ? "（试跑）" : late(now - due);
    const record = store.value.schedule[job.key] ??= { checked: now };
    record.runs = [...record.runs ?? [], { at: now, due, ...test ? { test } : {} }].slice(-10);
    if (job.action === "做") {
      const origin = "s-" + key;
      if (!agent.list().some(task => task.origin === origin)) {
        agent.send(`定时任务${test ? "试跑" : "到点了"}（${job.when}${test ? "" : lateness}）：${job.text}`, origin);
      }
    } else if (!store.value.outbox.some(item => item.key === "o-" + key)) {
      notify("o-" + key, job.text + lateness);
      agent.record(`（定时任务${test ? "试跑" : "到点"}：${job.when}）`, job.text + lateness);
    }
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
      const current = new Set<string>();
      let fired = false;
      for (const job of jobs) {
        if (current.has(job.key)) continue;
        current.add(job.key);
        const checked = records[job.key]?.checked;
        const due = checked === undefined || job.paused ? undefined : latest(job, checked, now);
        records[job.key] = { ...records[job.key], checked: now, ...due === undefined ? {} : { fired: due } };
        if (due === undefined) continue;
        fired = true;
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
        notify("e-" + digest(problem + now), `${scheduleNote} 有几行看不懂，这几行不会发：\n${problem}`);
      }
      unreadable = problem;
      store.save();
      flush();
      // The apps hear of jobs that fired and of the note edited by hand.
      const shape = JSON.stringify([jobs.map(job => [job.key, job.paused, job.line]), errors]);
      if (fired || shape !== seen) publishSchedule();
      seen = shape;
    } catch (error) {
      if (error instanceof StateError) return fail(error);
      console.error("Dou could not check the schedule:", errorMessage(error));
    } finally {
      ticking = false;
    }
  };
  const retry = setInterval(() => {
    if (!feishu && !feishuOff) void openFeishu();
    answerAll();
    void tick();
  }, 60_000);
  const fromFeishu = async ({ id, text, images: pictures, quote, unread }: Message) => {
    // A message Feishu delivers again after a restart is already a task.
    if (agent.list().some(task => task.origin === id)) return;
    // A command's reply ends the message; a queued task's notice does not, its answer will.
    const reply = (text: string) => void feishu?.reply(id, text, "c-" + id)
      .then(() => { if (!agent.list().some(task => task.origin === id && !ended(task))) feishu?.done(id); })
      .catch(error => console.error("Dou could not reply on Feishu:", errorMessage(error)));
    if (unread) return reply(unread);
    if (!text.trim() && !pictures.length) return reply("这条里没有文字或图片。");
    feishu?.react(id);
    try {
      command(text.trim(), reply, id, await Promise.all(pictures.map(bytes => images.save(bytes))), quote);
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
    const unseen = list.filter(task => !task.delivered && !task.origin && ended(task));
    const summary = [taskList(list.filter(task => task.status === "进行中" || task.status === "排队中")), ...unseen.map(taskResult)];
    write(socket, { type: "snapshot", text: summary.filter(Boolean).join("\n\n") });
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
    const current = agent.current;
    if (current) {
      write(socket, { type: "busy", id: current.id });
      write(socket, { type: "text", text: `Dou #${current.id} › ` });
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
      }));
    });
  });

  // A line from any entrance; `origin` is the Feishu message it came in, a scheduled job's key, or the app.
  function command(line: string, reply: (text: string) => void, origin?: string, pictures: string[] = [], quote?: Quote) {
    const [name, argument] = line.split(/\s+/u, 2);
    const id = Number(argument);
    const validID = argument && /^\d+$/u.test(argument) && Number.isSafeInteger(id) && id > 0;
    const find = (id: number) => agent.list().find(task => task.id === id);
    switch (name) {
      case "/tasks": return reply(taskList(agent.list().filter(task => task.background || task.status === "排队中")) || "还没有后台任务。");
      case "/show": {
        const task = validID ? find(id) : undefined;
        return reply(!validID ? "用法：/show 编号" : !task ? `没有任务 #${id}。` : task.status === "进行中" || task.status === "排队中" ? taskList([task]) : taskResult(task));
      }
      case "/stop": return reply(!validID ? "用法：/stop 编号" : agent.stop(id) ? `Dou #${id} · 已停止` : `没有正在进行或排队的任务 #${id}。`);
      case "/bg": {
        // A terminal sees the move in the conversation itself.
        if (agent.background("manual")) return origin ? reply("已转到后台，做完告诉你。") : undefined;
        return reply(agent.busy ? "后台已经有两件事在做，先等一件做完，或用 /stop 停掉一件。" : "现在没有正在做的事。");
      }
      case "/trace": {
        const task = argument ? (validID ? find(id) : undefined) : agent.list().at(-1);
        return reply(argument && !validID ? "用法：/trace [编号]" : traceText(task, task ? trace.read(task.id) : []));
      }
      case "/schedule":
        return void workspace.schedule().then(schedule => reply(scheduleText(schedule, store.value.schedule, Boolean(feishu))),
          error => reply(errorMessage(error)));
      case "/new":
        if (agent.busy) return reply("Dou 正在做一件事，做完或用 /bg 转到后台后再开新对话。");
        agent.reset();
        return reply("已开始新对话。");
    }
    if (line.startsWith("/")) return reply("没有这个命令。可用：/tasks /show /stop /bg /trace /schedule /new /quit");
    const task = agent.send(line, origin, pictures, quote);
    if (task.status === "排队中") reply(`（#${task.id} 已排队，前面的做完或转到后台后处理；/stop ${task.id} 可取消）`);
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
        model: model.name,
        items: [...agent.list().map(item), ...store.value.notices.map(noticeItem)].sort((left, right) => left.at - right.at),
      }),
      // A command answers with its reply; a message answers with the task it became, whose progress follows as events.
      message: async (text, pictures) => {
        const line = text.trim();
        if (line.startsWith("/")) return new Promise(resolve => command(line, reply => resolve({ reply }), app));
        return { task: agent.send(line, app, await Promise.all(pictures.map(bytes => images.save(bytes)))).id };
      },
      image: async name => ({ url: await images.url(name) }),
      stop: id => ({ ok: agent.stop(id) }),
      background: id => ({ ok: agent.current?.id === id && Boolean(agent.background("manual")) }),
      undo: async id => {
        await agent.undo(id);
        if (agent.list().find(task => task.id === id)?.changes.includes(scheduleNote)) publishSchedule();
        return { ok: true };
      },
      // Pausing, resuming and deleting change the job's line and commit it; the conversation hears of it as an event, and the
      // agent's memory too, so a later message about the job has its context.
      job: async (key, action) => {
        if (action === "run") {
          const job = (await workspace.schedule()).jobs.find(job => job.key === key);
          if (!job) throw new Error("这个定时任务已经不在了");
          if (!feishu) throw new Error("飞书没开，试跑发不出去");
          const now = Date.now();
          fire(job, now, now, true);
          store.save();
          flush();
        } else {
          const { events } = await workspace.changeJob(key, action);
          for (const event of events) notify("a-" + digest(event + Date.now()), event, app);
          if (events.length) agent.record("（在 app 里改了定时任务）", events.join("；"));
          store.save();
        }
        publishSchedule();
        return { ok: true };
      },
      schedule: scheduleData,
      note: path => workspace.note(path),
    }, fail);
    await agent.resume();
    await openFeishu();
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
