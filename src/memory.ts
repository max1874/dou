import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { when } from "./schedule.ts";

export type Said = {
  at: number;
  prompt: string;
  reply: string;
  topic?: string;
  entrance?: "app" | "feishu" | "terminal" | "schedule";
  // A uniquely matched transcript-only line in this day's file that this snapshot supersedes.
  replaces?: string;
  // The task's own words and evidence for the apps. The transcript above also tells the model
  // what happened (stopped, changes committed, etc.). Older records contain only the transcript.
  task?: {
    id: number; status: string; prompt: string; text: string; background: boolean;
    citations: { path: string; line: number; quote: string }[];
    links?: { url: string; title: string }[];
    quote?: { from: "dou" | "user"; text: string; images: number };
    changes: string[]; commit: string;
  };
};

const maxRecalled = 20;
const maxTextChars = 1500;
const beijing = 8 * 3600_000;
const movingStub = "（这件事转到后台接着做，做完再说）";
export const dayOf = (time: number) => new Date(time + beijing).toISOString().slice(0, 10);

// Everything said to Dou and what it answered, kept for good: one JSON line per turn, a file per Beijing day, in the private
// state. The model is shown only the newest turns; `dou-tool recall` reaches the rest, so nothing said is forgotten (AGENTS.md:
// Dou is someone Max talks to, not a chat). A turn that cannot be kept is reported to the host log and does not stop the agent.
export class Memory {
  readonly #directory: string;
  // Whether this state kept nothing yet, so what it already holds can be written down once.
  readonly empty: boolean;

  constructor(state: string) {
    this.#directory = join(state, "memory");
    this.empty = !existsSync(this.#directory);
    mkdirSync(this.#directory, { recursive: true, mode: 0o700 });
  }

  keep(said: Said) {
    try {
      appendFileSync(join(this.#directory, dayOf(said.at) + ".jsonl"), JSON.stringify(said) + "\n", { mode: 0o600 });
      return true;
    } catch (error) {
      console.error("Dou could not keep what was said:", error);
      return false;
    }
  }

  // The task in state is the last source for its evidence on eviction, and for a changed commit
  // on undo. Amend only that day's file. A legacy transcript has no task number: replace it only
  // when its original time, topic and full exchange identify one line.
  preserve(said: Said & { task: NonNullable<Said["task"]> }, previous: Said = said) {
    try {
      const rows = this.#day(dayOf(said.at));
      const stored = rows.find(row => row.task?.id === said.task.id)?.task;
      if (stored) {
        if (stored.status === said.task.status && stored.commit === said.task.commit) return true;
        return this.keep(said);
      }
      const legacy = rows.filter(row => !row.task && row.at === previous.at && row.topic === previous.topic &&
        row.prompt === previous.prompt && row.reply === previous.reply);
      return this.keep(legacy.length === 1 ? { ...said, replaces: legacy[0]!.id } : said);
    } catch (error) {
      console.error("Dou could not preserve the task's archive:", error);
      return false;
    }
  }

  // Task IDs survive eviction and restart. If recovery appended a newer outcome for the same
  // task, every reader gets it once. Old lines keep their existing IDs.
  #day(day: string) {
    const file = join(this.#directory, day + ".jsonl");
    const rows = new Map<string, Said & { id: string }>();
    if (existsSync(file)) {
      const lines = readFileSync(file, "utf8").split("\n").filter(Boolean);
      for (const [index, line] of lines.entries()) {
        try {
          const said: Said = JSON.parse(line);
          const id = said.task ? "t" + said.task.id : `m-${day}-${index}`;
          if (said.replaces) rows.delete(said.replaces);
          rows.set(id, { ...said, id });
        } catch { /* Ignore an unreadable line without losing the rest of the day. */ }
      }
    }
    return [...rows.values()].sort((a, b) => a.at - b.at);
  }

  recall(args: { words?: unknown; day?: unknown }) {
    const words = typeof args.words === "string" ? args.words.toLowerCase().split(/\s+/u).filter(Boolean) : [];
    const day = typeof args.day === "string" ? args.day.trim() : "";
    if ((args.words !== undefined && typeof args.words !== "string") || (day && !/^\d{4}-\d\d-\d\d$/u.test(day))) {
      throw new Error("invalid recall arguments: give words, a day as YYYY-MM-DD, both, or neither for recent turns");
    }
    const found: object[] = [];
    for (const date of day ? [day] : this.days()) {
      for (const said of this.#day(date).reverse()) {
        const combined = (said.prompt + "\n" + said.reply).toLowerCase();
        if (!words.every(word => combined.includes(word))) continue;
        const cut = (text: string) => text.length > maxTextChars ? text.slice(0, maxTextChars) + "…" : text;
        const daysAgo = Math.floor((Date.parse(dayOf(Date.now())) - Date.parse(dayOf(said.at))) / 86_400_000);
        found.push({
          time: when(said.at, 0),
          ago: daysAgo === 0 ? "today" : daysAgo === 1 ? "yesterday" : `${daysAgo} days ago`,
          user: cut(said.prompt),
          dou: cut(said.reply),
          ...said.task ? { task: said.task.id, entrance: said.entrance, status: said.task.status,
            citations: said.task.citations, links: said.task.links ?? [] } : {},
        });
        if (found.length === maxRecalled) return { turns: found, more: true };
      }
    }
    return { turns: found };
  }

  // All Beijing dates (YYYY-MM-DD, newest first) that have archived turns.
  days(): string[] {
    if (!existsSync(this.#directory)) return [];
    return readdirSync(this.#directory)
      .filter(name => /^\d{4}-\d\d-\d\d\.jsonl$/u.test(name))
      .map(name => name.slice(0, 10))
      .sort()
      .reverse();
  }

  // Chronological archived turns across all days (or one specific YYYY-MM-DD day),
  // omitting transient background placeholders and silent NO_ALERT monitor stubs.
  entries(day?: string): (Said & { id: string })[] {
    if (day && !/^\d{4}-\d\d-\d\d$/u.test(day)) return [];
    return (day ? [day] : this.days().reverse()).flatMap(date => this.#day(date))
      .filter(said => said.task || (said.at && said.reply && said.reply !== movingStub && !/^`?NO_ALERT`?\b/u.test(said.reply.trim())));
  }

  // Returns a chronological digest of one Beijing day's conversation for consolidating unwritten decisions into ~/AI.
  digest(rawDay?: unknown) {
    const day = typeof rawDay === "string" && rawDay.trim() ? rawDay.trim() : dayOf(Date.now());
    if (!/^\d{4}-\d\d-\d\d$/u.test(day)) throw new Error("invalid day: expected YYYY-MM-DD");
    const turns: { time: string; user: string; dou: string }[] = [];
    let chars = 0;
    let truncated = false;
    for (const said of this.#day(day)) {
      const user = said.prompt.length > 800 ? said.prompt.slice(0, 800) + "…" : said.prompt;
      const dou = said.reply.length > 1000 ? said.reply.slice(0, 1000) + "…" : said.reply;
      if (chars + user.length + dou.length > 36_000) {
        truncated = true;
        break;
      }
      chars += user.length + dou.length;
      turns.push({ time: when(said.at, 0), user, dou });
    }
    return { day, count: turns.length, ...(truncated ? { truncated: true } : {}), turns };
  }
}
