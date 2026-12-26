import { appendFileSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";

const keepDays = 14;
// What one command may print before exec cuts it is 32 KiB.
const pageBytes = 30_000;

export type Entry = { time: string; task: number; kind: string } & Record<string, unknown>;

// The Beijing day.
const day = (time: number) => new Date(time + 8 * 3_600_000).toISOString().slice(0, 10);
const minute = (time: number) => new Date(time + 8 * 3_600_000).toISOString().slice(0, 16).replace("T", " ");

const oneLine = (text: unknown, max: number) => middle(String(text ?? "").replace(/\s+/gu, " ").trim(), max);
// A cut may fall inside a character, which the model's API refuses.
const middle = (text: string, max: number) =>
  text.length <= max ? text : `${text.slice(0, max / 2)} …（略 ${text.length - max} 字）… ${text.slice(-max / 2)}`.toWellFormed();
const seconds = (ms: unknown) => `${(Number(ms) / 1000).toFixed(1)} 秒`;

// Every model call and tool call of every task, in full, one JSON line each, a file per day under the workspace's private
// state. It is what tuning, the benchmark and Dou's own look back at night read; it is kept for two weeks. A trace that
// cannot be written must not stop the agent: the first failure goes to the host log and tracing stops.
export class Trace {
  readonly #directory: string;
  #today = "";
  #failed = false;
  // When this Dou was put here, which its own file tells. Every line carries it: a task may go on across an update, and an
  // older Dou goes on working for a while beside the new files.
  readonly #updated: number;

  constructor(state: string, updated = statSync(import.meta.filename).ctimeMs) {
    this.#updated = updated;
    this.#directory = join(state, "trace");
    try {
      mkdirSync(this.#directory, { recursive: true, mode: 0o700 });
    } catch (error) {
      this.#fail(error);
    }
  }

  get updated() { return minute(this.#updated); }

  #fail(error: unknown) {
    if (!this.#failed) console.error("Dou could not write its trace:", error);
    this.#failed = true;
  }

  #files() {
    return readdirSync(this.#directory).filter(name => /^\d{4}-\d\d-\d\d\.jsonl$/u.test(name)).sort();
  }

  write(entry: { task: number; kind: string } & Record<string, unknown>) {
    if (this.#failed) return;
    try {
      const today = `${day(Date.now())}.jsonl`;
      if (today !== this.#today) {
        this.#today = today;
        const oldest = `${day(Date.now() - keepDays * 86_400_000)}.jsonl`;
        for (const name of this.#files()) if (name < oldest) rmSync(join(this.#directory, name), { force: true });
      }
      appendFileSync(join(this.#directory, today), JSON.stringify({ time: new Date().toISOString(), ...entry, dou: this.#updated }) + "\n", { mode: 0o600 });
    } catch (error) {
      this.#fail(error);
    }
  }

  // The day's lines of the kinds asked for. A task's first line holds its whole prompt, so the kind is read before the line is.
  #entries(name: string, kinds: string, task = "\\d+"): Entry[] {
    const wanted = new RegExp(`^\\{"time":"[^"]+","task":${task},"kind":"(?:${kinds})"`, "u");
    return readFileSync(join(this.#directory, name), "utf8").split("\n").flatMap(line => {
      if (!wanted.test(line)) return [];
      try { return [JSON.parse(line) as Entry]; } catch { return []; }
    });
  }

  // What was asked of Dou and how it went, a line each, oldest first: yesterday's tasks, a day's, or those of two weeks whose
  // words hold any of the given ones (no words: all of them).
  tasks({ day: asked, words }: { day?: unknown; words?: unknown }): string[] {
    const said = typeof words !== "string" ? undefined : words.toLowerCase().split(/\s+/u).filter(Boolean);
    if (asked !== undefined && !/^\d{4}-\d\d-\d\d$/u.test(String(asked))) throw new Error("invalid day: expected YYYY-MM-DD");
    const wanted = asked ? String(asked) : said ? undefined : day(Date.now() - 86_400_000);
    // A task may begin days before it ends, or be judged after midnight.
    const last = wanted && `${day(Date.parse(`${wanted}T00:00:00+08:00`) + 86_400_000)}.jsonl`;
    const entries = this.#files().filter(name => !last || name <= last).flatMap(name => this.#entries(name, "tool|end|outcome"));
    return entries.filter(({ kind, entrance, time }) => kind === "end" && entrance !== "schedule" && (!wanted || day(Date.parse(time)) === wanted)).flatMap(end => {
      if (said?.length && !said.some(word => String(end.prompt ?? "").toLowerCase().includes(word))) return [];
      const calls = entries.filter(({ kind, task }) => kind === "tool" && task === end.task);
      const outcome = entries.find(({ kind, task, result }) => kind === "outcome" && task === end.task && result);
      const failed = calls.filter(({ error }) => error).length;
      return [`- #${end.task} ${day(Date.parse(end.time))}「${oneLine(end.prompt, 160)}」${seconds(end.ms)}，${calls.length} 次调用` +
        (failed ? `（${failed} 次失败）` : "") + `，${end.status}` + (outcome ? `，${outcome.result}：${oneLine(outcome.why, 200)}` : "")];
    });
  }

  // The same for Dou's own reading, as far as one command may print, or one task call by call.
  review({ day, words, task, from }: { day?: unknown; words?: unknown; task?: unknown; from?: unknown }): string {
    if (task !== undefined) return this.#told(Number(task), Math.max(1, Number(from) || 1));
    const rows = this.tasks({ day, words });
    let first = rows.length;
    for (let left = pageBytes; first && (left -= Buffer.byteLength(rows[first - 1]!) + 1) >= 0;) first--;
    return [...first ? [`（更早的 ${first} 件没有列出：用 --day 看某一天，或把 --words 说得更具体）`] : [], ...rows.slice(first)].join("\n") || "（没有）";
  }

  #told(task: number, from: number): string {
    if (!Number.isSafeInteger(task)) throw new Error("review needs a task's number");
    const entries = this.#files().flatMap(name => this.#entries(name, "model|tool|end|outcome", String(task)));
    const end = entries.findLast(({ kind }) => kind === "end");
    if (!end) throw new Error(`no finished task #${task} in the last ${keepDays} days`);
    const outcome = entries.findLast(({ kind, result }) => kind === "outcome" && result);
    const tools = entries.filter(({ kind }) => kind === "tool");
    const slow = tools.map(({ ms }, index) => ({ ms: Number(ms), index })).filter(({ ms }) => ms >= 2_000).sort((a, b) => b.ms - a.ms).slice(0, 6);
    const calls = tools.map(({ name, ms, error, arguments: given, result, dou }, index) =>
      `## ${index + 1}. ${name}，${seconds(ms)}${error ? "，失败" : ""}${dou === this.#updated ? "" : "，更新前"}\n${middle(String(given), 2_000)}\n→ ${middle(String(error ?? result ?? ""), 4_000)}`);
    let page = `# #${task} ${day(Date.parse(end.time))}，${seconds(end.ms)}，${calls.length} 次调用，${end.status}` +
      `${outcome ? `，${outcome.result}：${outcome.why}` : ""}\n用户：${end.prompt}\n回复：${middle(String(entries.findLast(({ kind, content }) => kind === "model" && content)?.content ?? ""), 2_000)}` +
      (slow.length ? `\n最慢的几步：${slow.map(({ ms, index }) => `第 ${index + 1} 步 ${seconds(ms)}`).join("，")}` : "");
    for (let index = from - 1; index < calls.length; index++) {
      if (index >= from && Buffer.byteLength(page) + Buffer.byteLength(calls[index]!) > pageBytes) return `${page}\n\n还有：dou-tool review --task ${task} --from ${index + 1}`;
      page += "\n\n" + calls[index];
    }
    return page;
  }
}
