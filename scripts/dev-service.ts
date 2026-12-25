// A throwaway Dou for building and checking the apps: the real service, on a fixture workspace, with a conversation seeded
// from every entrance and a scripted stand-in model, serving the app interface on <host>:<port>. It is not Max's Dou.
// Usage: node scripts/dev-service.ts <port> <directory> [host]   (0.0.0.0 lets a phone on the home network reach it)
// Prints the account file to point an app at (DOU_ACCOUNT_FILE for the macOS app). Messages: anything is looked up and
// answered with a citation; one containing 记 edits a note; one containing 提醒 adds a scheduled job; one containing 慢 runs
// 45 s, still in the conversation until another message arrives; one containing 长 streams a long answer fast, as a real
// model does; one containing 登录 says a sign-in link and waits 90 s for the sign-in, as `lark-cli auth login --device-code`
// does. DOU_DEV_CORE=<an app's Contents/Resources/DouCore/src/client.js> serves that packaged Core instead of this
// repository's, run by this same Node (the app's own is Contents/Helpers/dou-node). Held-to-talk clips are transcribed for
// real when DOU_ASR_API_KEY is given (`open-agent-keys run DOU_ASR_API_KEY=VOLC_SPEECH_API_KEY -- node …`).
import { execFileSync, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { digest, parseSchedule } from "../src/schedule.ts";

const [port, directory, host = "127.0.0.1"] = [Number(process.argv[2]), process.argv[3], process.argv[4]];
if (!port || !directory) throw new Error("usage: node scripts/dev-service.ts <port> <directory>");
const repo = join(dirname(fileURLToPath(import.meta.url)), "..");
rmSync(directory, { recursive: true, force: true });
const workspace = join(directory, "notes");
// The Beijing day this many days from now, for a list that always has something today and this week.
const date = (days: number) => new Date(Date.now() + 8 * 3600_000 + days * 86400_000).toISOString().slice(0, 10);
const files: Record<string, string> = {
  "Me/关于我.md": "# 关于我\n\n- 住北京，用一台 Mac 和一部 iPhone。\n\n## 还没办完的\n\n- 复联 5：等 12-26 的场次。\n",
  "INDEX.md": "- Decisions.md 已定的决定，新的也记在这里\n- Guides/ 操作指南\n- 定时任务.md 定时提醒\n",
  "Decisions.md": "# 决定\n\n- 2026-11-01 启动器用 Raycast\n- 2026-11-12 截图统一用 CleanShot X\n- 2026-11-18 Dou 替代 Hermes\n",
  "Guides/Mac快捷键.md": "# Mac 快捷键\n\n## 启动\n\n- 打开 Raycast：连按两下 ⌘\n- 截图：⇧⌘4（CleanShot X 接管）\n- 切换输入法：Caps Lock\n",
  "定时任务.md": "# 定时任务\n\n时间都是北京时间。\n\n## 任务\n\n- 每月 5 日 08:00 · 发「换视频会员」：该换视频会员了\n" +
    "- 每年农历八月十五 09:00 · 发「🥮 中秋」：今天中秋\n- 每天 22:00 · 做「🌤️ 明日天气」：查明天北京的天气，一句话告诉我\n- （停）每天 23:00 · 发「读书」：该读书了\n" +
    `- ${date(-6)} 起每天 00:05 · 发「领云盘空间」：云盘送的 200 GB 还没领，做完了告诉我停掉\n- 每天 23:50 · 发「给猫添水」：睡前给猫添水\n` +
    `- ${date(1)} 09:00 · 发「取干洗的大衣」：大衣洗好了，凭短信取\n- ${date(1)} 10:30 · 发「给植物浇水」：阳台的龟背竹和绿萝\n` +
    `- ${date(3)} 08:00 · 发「交物业费」：交物业费\n- ${date(3)} 10:00 · 发「约洗牙」：打电话约这周末洗牙\n- ${date(5)} 20:00 · 发「看书展的票」：看书展的票\n` +
    `- ${date(9)} 00:00 · 发「🎂 小林生日」：今天是小林生日，记得送祝福\n- 每月 1 日 08:00 · 发「交水电费」：今天 1 号，记得交水电费\n` +
    "- 每年 7 月 1 日 09:00 · 发：💊 医疗险今天续费，核对一下扣款的卡\n" +
    "- 每天 09:00 · 做「✈️ 东京机票」：看 5 月去东京的往返票，低于 2,000 元告诉我，否则只回复 `NO_ALERT`\n" +
    "- 每周日 09:00 · 做「📚 新书」：这一周科幻新书，挑三本\n- 每周五 10:00 · 做「📷 相机固件」：相机出了新固件告诉我，否则只回复 `NO_ALERT`\n" +
    // Rules written with a date, some with a placeholder: the apps show them in words, filled in.
    "- 2024-03-16 起每 100 天 00:00 · 发「🏠 搬进新家 {天数} 天」：搬进新家已经 {天数} 天\n- 2024-03-16 起每年 09:00 · 发「🏠 搬家 {周年} 周年」：搬进新家 {周年} 周年\n" +
    "- 2027-06-27 前 30、7、1 天 09:00 · 发「续 example.com」：example.com 还有 {剩余天数} 天到期\n" +
    `- 每 5 分钟，至 ${date(16)} · 看「🎬 复联放票」：` + "scripts/showtimes.mjs 38685\n",
  "scripts/showtimes.mjs": "console.log(\"《复仇者联盟5》12 月 26 日有票了：16:40 2D 原版 6号厅\");\n",
  "Life/家电.md": "# 家电\n\n## 洗碗机\n\n- 滤网每两周冲一次，盐用到红灯亮再加\n\n## 净水器\n\n- PP 棉半年一换，下次 2027 年 5 月\n",
  "Travel/东京.md": "# 东京\n\n## 五月的机票\n\n- 往返 2,380 元起，等到 2,000 元再买\n\n## 住处\n\n- 上野一带，离车站走路十分钟以内\n",
  "Lists/待读.md": "# 待读\n\n- 《深空信号》，小林推荐的\n",
  "Money/信用卡/2026-11.md": "# 招行信用卡 2026 年 11 月\n\n| 日期 | 商户 | 金额 |\n| --- | --- | --- |\n| 11-03 | Apple iCloud+ | 68.00 |\n" +
    "| 11-03 | Apple | 68.00 |\n| 11-08 | 滴滴出行 | 32.50 |\n| 11-21 | 京东 | 1,299.00 |\n",
  "Insurance/保单.md": "# 保单\n\n- 重疾险 · 平安 · 每年 3 月 12 日续费 · 6,820 元\n- 医疗险 · 众安 · 每年 7 月 1 日续费 · 368 元\n" +
    "- 车险 · 人保 · 每年 9 月 26 日续费 · 4,150 元\n",
};
for (const [path, text] of Object.entries(files)) {
  mkdirSync(dirname(join(workspace, path)), { recursive: true });
  writeFileSync(join(workspace, path), text);
}
execFileSync("git", ["init", "--quiet", "--initial-branch=main", workspace]);
const git = (...args: string[]) => execFileSync("git", ["-C", workspace, "-c", "user.name=Dou fixture", "-c", "user.email=fixture@localhost", ...args], { encoding: "utf8" }).trim();
git("add", "-A");
git("commit", "--quiet", "-m", "Fixture");
// The commit all the seeded notes came in, for the tasks that say they wrote one.
const revision = git("rev-parse", "HEAD");

// The seeded conversation, oldest first: one of each entrance, a change, a scheduled message, a failure.
const real = realpathSync(workspace);
// Under the system temporary directory: the service's socket path must stay short.
const base = mkdtempSync(join(tmpdir(), "dou-dev."));
const state = join(base, createHash("sha256").update(real).digest("hex").slice(0, 20));
mkdirSync(state, { recursive: true, mode: 0o700 });
const hour = 3600_000, now = Date.now();
const task = (id: number, ago: number, origin: string | undefined, prompt: string, result: string, more: object = {}) => ({
  id, at: now - ago, prompt, status: "已完成", background: false, delivered: true, ...origin ? { origin } : {}, result,
  steps: [], sources: ["Me/关于我.md", "INDEX.md"], citations: [], changes: [], commit: "", events: [], took: 4200, step: 1, attempts: 1, ...more,
});
const tasks = [
  task(1, 26 * hour, "app", "我打开 Raycast 的快捷键是什么？", "连按两下 ⌘。", {
    steps: [{ name: "grep", subject: "Raycast" }, { name: "read", subject: "Guides/Mac快捷键.md" }],
    citations: [{ path: "Guides/Mac快捷键.md", line: 5, quote: "打开 Raycast：连按两下 ⌘" }] }),
  task(2, 5 * hour, "om_seed", "记一下：截图统一用 CleanShot X", "记到 Decisions.md 里了。", {
    steps: [{ name: "read", subject: "Decisions.md" }, { name: "edit", subject: "Decisions.md" }],
    changes: ["Decisions.md"], commit: "已提交 4f2a9c1" }),
  task(3, 2 * hour, "s-seed", "定时任务到点了（每天 22:00）：查明天北京的天气，一句话告诉我",
    // Ranges in tildes, as the weather job writes them: only `~~` may strike through (five replies lost words to it in December).
    "明天北京晴，-3~6 度，北风 2~3 级，早上出门多穿一件。"),
  task(6, 30 * 60_000, "app", "每月 5 号提醒我换视频会员", "加好了，下次是 12 月 5 日 08:00。", {
    steps: [{ name: "read", subject: "定时任务.md" }, { name: "edit", subject: "定时任务.md" }], changes: ["定时任务.md"],
    commit: "已提交 a1b2c3d", events: ["已加定时任务 · 每月 5 日 08:00 · 该换视频会员了"], took: 13700 }),
  task(4, 40 * 60_000, "app", "这周定下来哪些事？",
    "这周定了两件事：\n\n- **截图**统一用 CleanShot X（11 月 12 日）。\n- **Dou 替代 Hermes**，作为日常用的 agent（11 月 18 日）。\n\n另外启动器用 Raycast 是 11 月 1 日定的，不在这周。", {
    steps: [{ name: "read", subject: "Decisions.md" }],
    citations: [{ path: "Decisions.md", line: 4, quote: "截图统一用 CleanShot X" }, { path: "Decisions.md", line: 5, quote: "Dou 替代 Hermes" }] }),
  task(5, 10 * 60_000, "app", "把上个月的账单汇总一下", "", { status: "未完成", failure: "模型服务一直很忙，这次没有回复。" }),
  task(8, 8 * 60_000, "app", "两个保险方案差在哪？", "差在三处：\n\n- **保额**：A 是 50 万，B 是 80 万。\n- **免赔额**：A 每年", {
    status: "未完成", failure: "模型的连接断了，回复没写完。", steps: [{ name: "read", subject: "Insurance/方案对比.md" }] }),
  task(7, 5 * 60_000, "om_seed2", "我问这个", "GTA 6 在 Metacritic 上是 **99 分**，和《时之笛》并列史上最高；11 月 19 日发售。", {
    quote: { from: "user", text: "都是哪些游戏", images: 1 },
    steps: [{ name: "搜索", subject: "GTA 6 Metacritic score" }, { name: "打开", subject: "https://www.metacritic.com/game/grand-theft-auto-vi/" }],
    links: [{ url: "https://www.metacritic.com/game/grand-theft-auto-vi/", title: "Grand Theft Auto VI Reviews - Metacritic" },
      { url: "https://www.aa.com.tr/en/life/gta-vi", title: "GTA VI ties Metacritic record" }] }),
  task(9, 2 * 60_000, "app", "20:00 我还在公司呢\n周一到周五 9-21 是我的上班时间",
    "GT赛车7 那条提醒已改到每天 21:30 发（今晚第一次）；12-21 那条医院提醒原来也是 20:00，一并挪到了 21:30。你的上班时间（周一到周五 9–21）我也记下了，以后提醒不再排在傍晚这个时段。", {
    steps: [{ name: "read", subject: "定时任务.md" }, { name: "edit", subject: "定时任务.md" }],
    changes: ["定时任务.md", "Guides/个人常查资料.md"],
    commit: "+4 −3 行 · 已提交 5fc41f0 · 已推送",
    revision: "5fc41f0000000000000000000000000000000000",
    events: [
      "已改定时任务 · 2026-12-21 20:00 → 2026-12-21 21:30 · 🏥 明天要去医院，别忘了。",
      "已改定时任务 · 2026-12-16 起每天 20:00 → 2026-12-16 起每天 21:30 · 🎮 小黑盒 GT赛车7 登陆有礼还没弄：点击就送、不用跑比赛（第一阶段到 12-26，第二阶段 12-26 至 1-05）。https://api.xiaoheihe.cn/v3/bbs/app/api/web/share?h_camp=link&h_session_id=QR1jkMlx",
    ] }),
];
// DOU_DEV_THREAD=1: two tasks that went to the background and asked Max something, one answered in the conversation and done,
// one waiting on him; and one that went there and finished with nothing said in its thread.
if (process.env.DOU_DEV_THREAD) tasks.push(
  task(13, 25 * 60_000, "app", "在 nas 上", "开好了，净化器现在是睡眠模式。", {
    background: true, took: 61_000, steps: [{ name: "exec", subject: "连 NAS 看容器" }, { name: "exec", subject: "把净化器切到睡眠模式并读回" }] }),
  task(11, 50 * 60_000, "app", "整理一下今年的保险，列个续费时间表", "三份保单，按续费日排：\n\n| 续费日 | 保单 | 金额 |\n| --- | --- | --- |\n" +
    "| 3 月 12 日 | 重疾险 · 平安 | 6,820 元 |\n| 7 月 1 日 | 医疗险 · 众安 | 368 元 |\n| 9 月 26 日 | 车险 · 人保 | 4,150 元 |\n\n" +
    "一年合计 11,338 元。三个日子都加进了定时任务，各提前一周提醒你。", {
    background: true, took: 14 * 60_000, steps: [{ name: "locate", subject: "保险" }, { name: "read", subject: "Insurance/保单.md" },
      { name: "edit", subject: "定时任务.md" }],
    citations: [{ path: "Insurance/保单.md", line: 3, quote: "重疾险 · 平安 · 每年 3 月 12 日续费 · 6,820 元" }],
    changes: ["定时任务.md"], commit: "已提交 7c1e0b2", events: ["已加定时任务 · 每年 3 月 5 日、6 月 24 日、9 月 19 日 09:00 · 保险续费"],
    thread: [
      { at: now - 46 * 60_000, from: "dou", text: "车险的保单只找到 2025 年的那份。今年续保了吗？续了的话还是人保？", after: 2 },
      { at: now - 44 * 60_000, from: "max", text: "续了，还是人保", after: 2 },
    ] }),
  task(10, 44 * 60_000, "app", "续了，还是人保", "好，我接着排。", { steps: [{ name: "answer", subject: "整理一下今年的保险，列个续费时间表" }] }),
  task(12, 6 * 60_000, "app", "把 11 月的信用卡账单对一下，看看有没有重复扣款", "", {
    status: "进行中", background: true, steps: [{ name: "grep", subject: "Apple" }, { name: "read", subject: "Money/信用卡/2026-11.md" }],
    thread: [{ at: now - 2 * 60_000, from: "dou", text: "11 月 3 日有两笔 Apple 的 68 元：一笔是 iCloud+，另一笔对不上。你还有别的 Apple ID 在付钱吗？", after: 2 }] }),
);
// DOU_DEV_QUEUE=1: a slow message waiting for the conversation and a scheduled 做 job waiting behind it, as both wait after a
// restart: the message starts at launch and the job queues behind it.
const queued = { status: "排队中", delivered: false, result: "", sources: [], took: undefined, step: 0, attempts: 0 };
if (process.env.DOU_DEV_QUEUE) tasks.push(
  task(14, 2000, "app", "慢慢想一下", "", queued),
  task(15, 1000, "s-queue", "定时任务到点了（每天 22:00）：慢慢查一下明天北京的天气，一句话告诉我", "", queued));
// DOU_DEV_MANY=<n>: n more finished exchanges over the past days, for a conversation as long as Max's (60 or so live).
const answer = (n: number) => `## 第 ${n} 件\n\n` + Array.from({ length: 1 + n % 6 }, (_, line) =>
  `- **要点 ${line + 1}**：去年 11 月定下的做法是先查 \`Guides/Mac快捷键.md\`，再对一遍 [Decisions](Decisions.md)，金额 1,299.00 元。`).join("\n");
for (let n = 0; n < Number(process.env.DOU_DEV_MANY ?? 0); n++) tasks.push(task(100 + n, (30 + n * 3) * hour, "app", `第 ${n} 个问题：这件事当时怎么定的？`, answer(n)));
// DOU_DEV_EMPTY=1: a Dou nobody has spoken to yet.
if (process.env.DOU_DEV_EMPTY) tasks.length = 0;
// Notes the user told Dou to write, which the search page opens on.
for (const [index, path] of ["Life/家电.md", "Travel/东京.md", "Lists/待读.md", "Insurance/保单.md", "Guides/Mac快捷键.md", "Decisions.md"].entries()) {
  tasks.push(task(60 + index, (20 + index * 19) * hour, "app", "记一下：" + path, "记好了。", { changes: [path], commit: "已提交 " + revision.slice(0, 7), revision }));
}
if (process.env.DOU_DEV_EMPTY) tasks.length = 0;
tasks.sort((left, right) => left.at - right.at);
// Run history for the first job, so the apps' routine panel has something to show.
const day = 86400_000;
const seeded = parseSchedule(files["定时任务.md"]!).jobs;
const [first] = seeded;
const tickets = seeded.find(job => job.action === "看")!;
const weather = seeded.find(job => job.name === "明日天气")!, hundred = seeded.find(job => job.text.includes("{天数}"))!;
const nightly = (n: number) => { const due = Math.floor((now - n * day) / day) * day + 14 * 3600_000; return { at: due + 40_000, due }; };
// What the weather job said each of those nights, as its page lists it.
if (!process.env.DOU_DEV_EMPTY) ["北京多云 -2~7℃，北风 3 级", "北京小雪 -5~1℃，下午转晴，路上滑", "北京晴 -6~4℃", "北京晴 -4~6℃，早晚温差大", "北京阴 -3~3℃，有轻度霾"].forEach((said, index) => {
  const { at, due } = nightly(index + 1);
  tasks.push(task(80 + index, now - at, "s-" + digest(weather.key + due), "定时任务到点了（每天 22:00）：查明天北京的天气，一句话告诉我", said,
    index === 3 ? { status: "未完成", failure: "模型的连接断了，回复没写完。" } : index === 4 ? { status: "已停止", result: "" } : {}));
});
tasks.sort((left, right) => left.at - right.at);
const schedule = { [first!.key]: { checked: now, fired: now - 14 * day, runs: [
  { at: now - 45 * day + 60_000, due: now - 45 * day }, { at: now - 14 * day, due: now - 14 * day }, { at: now - 3 * 3600_000, due: now - 3 * 3600_000, test: true }] },
  [tickets.key]: { checked: now, fired: now - 2 * 60_000, told: "《复仇者联盟5》12 月 26 日有票了：16:40 2D 原版 6号厅", runs: [12, 7, 2].map((minutes, index) =>
    ({ at: now - minutes * 60_000, due: now - minutes * 60_000, result: index === 0 ? "told" as const : "same" as const })) },
  ...Object.fromEntries([["东京机票", "2,380 元，等到 2,000 元", 7], ["新书", "这周三本：《深空信号》《雾中城》《第七次重启》", 120], ["相机固件", "还是 1.0.2", 30]].map(([name, text, ago]) => {
    const at = now - Number(ago) * 3600_000;
    return [seeded.find(job => job.name === name)!.key, { checked: now, fired: at, runs: [{ at, due: at }], found: { at, text } }];
  })),
  [weather.key]: { checked: now, fired: nightly(1).due, runs: [5, 4, 3, 2, 1].map(nightly) },
  [hundred.key]: { checked: now, fired: now - 93 * day, runs: [193, 93].map(n => { const due = Math.floor((now - n * day + 8 * 3600_000) / day) * day - 8 * 3600_000; return { at: due + 30_000, due }; }) } };
writeFileSync(join(state, "state.json"), JSON.stringify({
  version: 1, workspace: real, afterID: 0, nextID: Math.max(16, ...tasks.map(({ id }) => id + 1)), tasks, schedule, outbox: [],
  history: tasks.filter(({ status }) => status !== "排队中").map(({ prompt, result }) => ({ prompt, reply: result, size: Buffer.byteLength(prompt + result) })),
  notices: process.env.DOU_DEV_EMPTY ? [] : [{ key: "o-seed", at: now - 3 * hour, text: "该换视频会员了" },
    { key: "a-seed", at: now - 20 * 60_000, text: "已暂停定时任务 · 每天 23:00 · 该读书了", entrance: "app" }],
}), { mode: 0o600 });

type Part = { type: string; text?: string; image_url?: { url: string } };
type Message = { role: string; content?: string | Part[] };
const text = (content: Message["content"]) => typeof content === "string" ? content : (content ?? []).map(part => part.text ?? "").join("");
const pictures = (content: Message["content"]) => Array.isArray(content) ? content.flatMap(part => part.image_url ? [part.image_url.url] : []) : [];
let calls = 0;
const call = (name: string, args: object) => ({ index: 0, id: `call_${++calls}`, type: "function", function: { name, arguments: JSON.stringify(args) } });
async function script(messages: Message[]): Promise<{ text?: string[]; calls?: object[]; pause?: number; refuse?: true }> {
  const last = messages.findLast(message => message.role === "user")!;
  // What Max said, without the reply rules the program appends to every message.
  const user = text(last.content).split("（The program adds what follows")[0]!.trim();
  // Says which images reach the model: this message's, by their declared type, and every one the conversation shows.
  // A message with images that says 坏 stands for a picture the provider refuses: HTTP 400, as DeepSeek answers one,
  // wherever in the request it is.
  if (messages.some(message => message.role === "user" && pictures(message.content).length && text(message.content).includes("坏"))) {
    return { refuse: true };
  }
  if (pictures(last.content).length || user.includes("这张图")) {
    const here = pictures(last.content).map(url => url.slice(5, url.indexOf(";")));
    return { text: [`这条带了 ${here.length} 张图（${here.join("、")}），`, `对话里一共看得到 ${messages.flatMap(message => pictures(message.content)).length} 张。`] };
  }
  const step = messages.slice(messages.findLastIndex(message => message.role === "user") + 1).filter(message => message.role === "assistant").length;
  // A task of DOU_DEV_THREAD: it looks, asks Max (once in the background), and answers once he has.
  // The message itself, without the list of background work that rides ahead of it.
  const said = user.replace(/^（Still running in the background[^\n]*\n/u, "");
  if (said.includes("账单对一下")) {
    if (step === 0) return { calls: [call("grep", { phrase: "Apple" })] };
    if (step === 1) return { calls: [call("read", { path: "Money/信用卡/2026-11.md" })] };
    if (!user.includes("The user: ")) {
      // A minute of thought first, so a new message of this has gone to the background when it asks.
      if (step === 2) return { text: Array.from({ length: said.includes("12 月") ? 50 : 0 }, () => ""), pause: 1000, calls: [call("exec", { command: "dou-tool ask \"11 月 3 日有两笔 Apple 的 68 元：一笔是 iCloud+，另一笔对不上。你还有别的 Apple ID 在付钱吗？\"", purpose: "问你" })] };
      return { text: ["我问你一下。"] };
    }
    return { text: ["对上了：", "另一笔是你美区 Apple ID 的 Apple Music，", "11 月没有重复扣款。"], pause: 300 };
  }
  // One containing 登录 says the link and waits for the sign-in in the same task, as a Feishu sign-in does.
  if (said.includes("登录")) {
    if (step === 0) return { calls: [call("exec", { command: "dou-tool say \"点这个链接授权飞书，我在这等着：https://accounts.feishu.cn/oauth/v1/device/verify?user_code=TEST-0001\"", purpose: "把链接发给你" })] };
    if (step === 1) return { calls: [call("exec", { command: "sleep 90", purpose: "等你在飞书里授权", timeout_ms: 120_000 })] };
    return { text: ["登上了，", "-87.4 记好了。"], pause: 150 };
  }
  // A message that answers what a background task asks is passed on to it.
  const waiting = /"id":(\d+),[^}]*"asking":/u.exec(user);
  if (waiting && !user.includes("慢")) {
    if (step === 0) return { calls: [call("exec", { command: `dou-tool answer ${waiting[1]}`, purpose: "转给那件事" })] };
    return { text: ["好，我接着对。"] };
  }
  // One containing 想想 looks something up, then thinks for 80 s before it says anything: long, but still in the conversation, and inside the 90 s a
  // request to the stand-in may take.
  if (said.includes("想想")) return step === 0 ? { calls: [call("grep", { phrase: "东京" })] } : { text: [...Array.from({ length: 80 }, () => ""), "带一个转换插头就够：日本是 A 型两脚，电压 100V，手机和电脑的充电器都能直接用。"], pause: 1000 };
  // One containing 长 streams a long answer the way a real model does: two characters at a time, 40 times a second.
  if (said.includes("长")) return { text: (answer(5) + "\n\n" + answer(11) + "\n\n" + answer(17)).repeat(2).match(/[\s\S]{1,2}/gu)!, pause: 25 };
  if (said.includes("慢")) return { text: Array.from({ length: 45 }, (_, index) => `第 ${index + 1} 秒。`), pause: 1000 };
  if (user.includes("提醒")) {
    if (step === 0) return { calls: [call("read", { path: "定时任务.md" })] };
    if (step === 1) return { calls: [call("edit", { path: "定时任务.md", old_text: "- （停）每天 23:00", new_text: "- 每周三 23:00 · 发：浇花\n- （停）每天 23:00" })] };
    return { text: ["加好了，", "每周三 23:00 ", "提醒你。"], pause: 150 };
  }
  if (user.includes("记")) {
    if (step === 0) return { calls: [call("read", { path: "Decisions.md" })] };
    if (step === 1) return { calls: [call("edit", { path: "Decisions.md", old_text: "- 2026-11-18 Dou 替代 Hermes\n",
      new_text: `- 2026-11-18 Dou 替代 Hermes\n- ${new Date().toISOString().slice(0, 10)} ${user.replace(/^.*?记[一下：:，, ]*/u, "")}\n` })] };
    return { text: ["记到 ", "Decisions.md ", "里了。"], pause: 150 };
  }
  if (step === 0) return { calls: [call("grep", { phrase: "Raycast" })] };
  if (step === 1) return { calls: [call("read", { path: "Decisions.md" })] };
  if (step === 2) return { calls: [call("exec", { command: "dou-tool cite Decisions.md \"启动器用 Raycast\"", purpose: "记下出处" })] };
  return { text: ["启动器", "用的是 ", "Raycast，", "这是 11 月 1 日", "定下来的。"], pause: 300 };
}
const model = createServer(async (request, response) => {
  const chunks: Buffer[] = [];
  for await (const chunk of request) chunks.push(chunk);
  const raw = Buffer.concat(chunks).toString();
  const reply = await script((JSON.parse(raw) as { messages: Message[] }).messages);
  if (reply.refuse) return response.writeHead(400, { "Content-Type": "application/json" }).end(JSON.stringify({ error: { message: "invalid image" } }));
  response.writeHead(200, { "Content-Type": "text/event-stream" });
  const send = (data: object) => response.write(`data: ${JSON.stringify(data)}\n\n`);
  await delay(400);
  for (const text of reply.text ?? []) {
    if (response.destroyed) return;
    send({ choices: [{ delta: { content: text }, finish_reason: null }] });
    await delay(reply.pause ?? 100);
  }
  if (reply.calls) send({ choices: [{ delta: { tool_calls: reply.calls }, finish_reason: null }] });
  send({ choices: [{ delta: {}, finish_reason: reply.calls ? "tool_calls" : "stop" }] });
  response.end("data: [DONE]\n\n");
});
await new Promise<void>(resolve => model.listen(0, "127.0.0.1", resolve));
const modelPort = (model.address() as { port: number }).port;

const service = spawn(process.execPath, [process.env.DOU_DEV_CORE ?? join(repo, "src/client.ts"), "--serve", "--workspace", workspace], {
  stdio: ["pipe", "inherit", "inherit"],
  env: { HOME: process.env.HOME, PATH: process.env.PATH, TMPDIR: process.env.TMPDIR, DOU_STATE_DIR: base,
    DOU_BASE_URL: `http://127.0.0.1:${modelPort}`, DOU_MODEL: "stand-in", DOU_HTTP: `${host}:${port}`,
    ...process.env.DOU_RELAY ? { DOU_RELAY: process.env.DOU_RELAY, DOU_LAN: process.env.DOU_LAN ?? `http://${host}:${port}` } : {},
    ...process.env.DOU_ASR_API_KEY ? { DOU_ASR_API_KEY: process.env.DOU_ASR_API_KEY } : {},
    GIT_AUTHOR_NAME: "Dou fixture", GIT_AUTHOR_EMAIL: "fixture@localhost", GIT_COMMITTER_NAME: "Dou fixture", GIT_COMMITTER_EMAIL: "fixture@localhost" },
});
console.log(`Dou for development on http://${host}:${port}; account file: ${join(state, "app.json")}`);
const stop = () => { service.kill("SIGTERM"); model.close(); };
service.on("exit", () => rmSync(base, { recursive: true, force: true }));
process.on("SIGTERM", stop);
process.on("SIGINT", stop);
service.on("exit", code => { model.close(); process.exitCode = code ?? 0; });
