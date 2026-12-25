import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { isSilentReply, when } from "./schedule.ts";

// The message a reply quotes: who said it, its words, when, and how many pictures it had (they lead the task's images). `id`
// is the item of the conversation it is in, which Dou looked it up by; for an answer of Dou's, `to` is what Max had said that
// it answered, and the pictures are that message's. A Feishu message Dou keeps no item for is quoted as Feishu returns it.
export type Quote = { id?: string; from: "dou" | "user"; text: string; images: number; at?: number; to?: string };
export type AddedInput = { at: number; offset: number };

export function asked({ prompt, quote }: { prompt: string; quote?: Quote }) {
  if (!quote) return prompt;
  const { from, text, images, at, to } = quote;
  const time = at ? `在 ${when(at, 0)} ` : "之前";
  const pictures = images ? `，带 ${images} 张图` : "";
  const said = to !== undefined
    ? `你（Dou）${time}回的${text ? `「${text}」` : "话"}，回的是我发的${pictures}${to ? `：「${to}」` : ""}`
    : `${from === "dou" ? "你（Dou）" : "我"}${time}发的${pictures}${text ? `：「${text}」` : ""}`;
  return `（这条回复的是${said}）\n${prompt}`;
}

// Offsets belong to the task's raw prompt. Its first quote is prepended only for the transcript.
export function inputParts(prompt: string, at: number, additions?: readonly AddedInput[], quote?: Quote) {
  const whole = [{ at, text: prompt }];
  if (!additions?.length) return whole;
  const prefix = asked({ prompt: "", quote });
  if (!prompt.startsWith(prefix)) return whole;
  const parts: typeof whole = [];
  let start = 0, time = at;
  for (const input of additions) {
    const next = prefix.length + input.offset;
    if (!Number.isSafeInteger(input.offset) || input.offset < 1 || next <= start + 1 || next >= prompt.length ||
        prompt[next - 1] !== "\n" || !Number.isSafeInteger(input.at) || !Number.isFinite(new Date(input.at + 8 * 3600_000).getTime())) return whole;
    parts.push({ at: time, text: prompt.slice(start, next - 1) });
    start = next;
    time = input.at;
  }
  parts.push({ at: time, text: prompt.slice(start) });
  return parts;
}

export function timedInputs(parts: readonly { at: number; text: string }[], now = Date.now()) {
  return parts.map(({ at, text }) => `[${when(at, now)}] ${text}`).join("\n");
}

export type Said = {
  at: number;
  prompt: string;
  reply: string;
  topic?: string;
  entrance?: "app" | "feishu" | "terminal" | "schedule";
  // The same notice key in recent and permanent history.
  notice?: string;
  // Something Dou should know that nobody said, such as a thing ticked off in an app: the conversation does not show it.
  quiet?: true;
  // A transcript predating structured tasks may still have independently verified source cards.
  citations?: { path: string; line: number; quote: string }[];
  // The task's own words and evidence for the apps. The transcript above also tells the model
  // what happened (stopped, changes committed, etc.). Older records contain only the transcript.
  task?: {
    id: number; status: string; prompt: string; words?: string; text: string; failure?: string; background: boolean; presented?: boolean;
    outcome?: { result: string; why: string };
    citations: { path: string; line: number; quote: string; source?: string }[];
    images?: string[];
    links?: { url: string; title: string }[];
    files?: { name: string; size: number; path: string; textPath?: string; source?: { message?: string; at?: number; quoted?: true } }[];
    quote?: Quote; additions?: AddedInput[];
    thread?: { at: number; from: "dou" | "max"; text: string; after: number }[];
    changes: string[]; commit: string; revision?: string;
  };
};
export type SavedTurn = Said & { task: NonNullable<Said["task"]> };
type ArchiveRow = Said & { id: string };

export const changeReceipt = (paths: string[], commit: string) => `（改动了 ${paths.join("、")}，${commit}）`;

// Older structured task snapshots kept the program's commit receipt and its short SHA.
// Only the workspace can resolve that reference and verify the commit belongs to this task.
export function changeRevision(task: Pick<SavedTurn["task"], "revision" | "changes" | "commit" | "status">) {
  if (!task.changes.length || task.status === "排队中" || task.status === "进行中") return;
  return task.revision ?? /^(?:(?:\+\d+(?: −\d+)?|−\d+) 行 · )?已提交 ([0-9a-f]{4,64})(?: · |$)/u.exec(task.commit)?.[1];
}

// Earlier receipts put the line count ahead of the undo label, which older apps read at the start.
export function displayCommit(commit: string) {
  return commit.replace(/^(.+? 行) · (已撤销，提交 [0-9a-f]+)(?= · |$)/u, "$2 · $1");
}

const maxRecalled = 20;
const maxTextChars = 1500;
const maxFiles = 10;
// Leave space for the cursor and for exec to JSON-encode stdout in its tool result.
const memoryPageBytes = 20 * 1024;
const beijing = 8 * 3600_000;
const movingStub = "（这件事转到后台接着做，做完再说）";
export const dayOf = (time: number) => new Date(time + beijing).toISOString().slice(0, 10);

// History searches only what was kept with the exchange. A later note edit cannot create a match.
export function matchesHistory(words: readonly string[], prompt: string, reply: string,
  files: readonly { name: string }[], citations: readonly { quote: string }[]) {
  return wordsHeld(words, prompt, reply, files, citations).length === words.length;
}

function wordsHeld(words: readonly string[], prompt: string, reply: string,
  files: readonly { name: string }[], citations: readonly { quote: string }[]) {
  if (!words.length) return [];
  const text = [prompt, reply, ...files.map(f => f.name), ...citations.map(c => c.quote)].join("\n").toLowerCase();
  return words.filter(word => text.includes(word));
}

// Keep the original spelling and context on both sides of each hit. Distant words
// in the same message get separate passages, adjacent words share one.
function excerpt(text: string, lower: string, words: string[], limit = maxTextChars) {
  if (text.length <= limit) return text;
  const phrase = words.join(" ");
  const together = phrase ? lower.indexOf(phrase) : -1;
  const hits = together >= 0 ? [[together, phrase.length]] : words.flatMap(word => {
    const at = lower.indexOf(word);
    return at < 0 ? [] : [[at, word.length]];
  }).sort((a, b) => a[0] - b[0]);
  if (!hits.length) hits.push([0, 0]);
  // Never cut a surrogate pair in half.
  const boundary = (i: number) => i > 0 && /[\uDC00-\uDFFF]/u.test(text.charAt(i)) ? i - 1 : i;
  const hitChars = hits.reduce((n, [, length]) => n + length, 0);
  const context = words.length ? Math.max(0, Math.min(448, Math.floor((limit - hitChars) / hits.length) - 2)) : limit;
  const parts: string[] = [];
  let end = 0, remaining = limit;
  for (const [at, length] of hits) {
    const width = Math.min(remaining, length + context);
    const start = Math.max(0, Math.min(text.length - width, at - Math.floor(context / 2)));
    const next = boundary(Math.min(text.length, start + width));
    const from = boundary(start);
    if (from > end) { parts.push("…"); remaining--; }
    if (next > end) {
      const passage = text.slice(Math.max(from, end), next);
      parts.push(passage);
      remaining -= passage.length;
    }
    end = Math.max(end, next);
    if (remaining <= 1) break;
  }
  if (end < text.length) parts.push("…");
  return parts.join("");
}

const inputsOf = (row: Said) => inputParts(row.prompt, row.at, row.task?.additions, row.task?.quote);

// Keep the time beside each passage even when the match is far into a long joined message.
function recalledWords(parts: ReturnType<typeof inputParts>, words: string[]) {
  if (parts.length === 1) return excerpt(parts[0]!.text, parts[0]!.text.toLowerCase(), words);
  const full = timedInputs(parts, 0);
  if (full.length <= maxTextChars) return full;
  const headings = timedInputs(parts.map(p => ({ at: p.at, text: "" })), 0);
  const limit = Math.floor((maxTextChars - headings.length) / parts.length) - 2;
  if (limit < 1) return excerpt(full, full.toLowerCase(), words);
  return timedInputs(parts.map(p => ({ at: p.at, text: excerpt(p.text, p.text.toLowerCase(), words, limit) })), 0);
}

type DigestRow = Pick<Said, "at" | "prompt" | "reply"> & { task?: number; fileCount?: number };

// Each joined input at its own time, the answer after the last of them.
function digestInputs(row: Said): DigestRow[] {
  const parts = inputsOf(row);
  return parts.map((part, i) => ({ at: part.at, prompt: part.text, reply: i === parts.length - 1 ? row.reply : "",
    task: row.task?.id, fileCount: i ? 0 : row.task?.files?.length }));
}

// A single exchange can exceed the shell's output limit. Cut it only between
// Unicode characters and keep each fragment attributed to its original speaker.
function digestFragment({ at, prompt, reply, task, fileCount }: DigestRow, offset: number) {
  const length = prompt.length + reply.length;
  if (offset && offset >= length) throw new Error("digest cursor is past the end of the turn; read the day again");
  const time = when(at, 0);
  let end = Math.min(length, offset + memoryPageBytes);
  for (;;) {
    const unit = end < prompt.length ? prompt.charCodeAt(end) : reply.charCodeAt(end - prompt.length);
    if (end !== prompt.length && unit >= 0xdc00 && unit <= 0xdfff) end--;
    const turn = { time, user: prompt.slice(offset, end),
      dou: reply.slice(Math.max(0, offset - prompt.length), Math.max(0, end - prompt.length)),
      ...(!offset && fileCount ? { task, fileCount } : {}),
      ...(offset ? { continued: true } : {}) };
    const bytes = Buffer.byteLength(JSON.stringify(turn)) + 1;
    if (bytes <= memoryPageBytes) return { turn, bytes, next: end < length ? end : undefined };
    end = offset + Math.floor((end - offset) / 2);
  }
}

// Everything said to Dou and what it answered, kept for good: one JSON line per turn, a file per Beijing day, in the private
// state. The model is shown only the newest turns; `dou-tool recall` reaches the rest, so nothing said is forgotten (AGENTS.md:
// Dou is someone Max talks to, not a chat). A turn that cannot be kept is reported to the host log and does not stop the agent.
export class Memory {
  readonly #directory: string;
  #imageNames?: Set<string>;
  // Source cards recovered once (2026-12-01) for answers kept before tasks recorded their own, by the row they belong to.
  readonly #cards: Record<string, { citations: NonNullable<Said["citations"]> }> = {};

  constructor(state: string) {
    this.#directory = join(state, "memory");
    mkdirSync(this.#directory, { recursive: true, mode: 0o700 });
    const cards = join(this.#directory, "legacy-source-cards.json");
    if (existsSync(cards)) {
      try { this.#cards = JSON.parse(readFileSync(cards, "utf8")); }
      catch (error) { console.error("Could not read older source cards:", error); }
    }
  }

  keep(said: Said) {
    try {
      appendFileSync(join(this.#directory, dayOf(said.at) + ".jsonl"), JSON.stringify(said) + "\n", { mode: 0o600 });
      for (const name of said.task?.images ?? []) this.#imageNames?.add(name);
      return true;
    } catch (error) {
      console.error("Dou could not keep what was said:", error);
      return false;
    }
  }

  // One scan after a restart; subsequent appends update the same set. If a day cannot
  // be read, let the caller skip deletion instead of losing a photograph.
  hasImage(name: string) {
    if (!this.#imageNames) {
      const names = new Set<string>();
      for (const day of this.days()) {
        for (const line of this.#dayText(day).split("\n")) {
          if (!line.includes('"images"')) continue;
          const row: Said = JSON.parse(line);
          for (const image of row.task?.images ?? []) names.add(image);
        }
      }
      this.#imageNames = names;
    }
    return this.#imageNames.has(name);
  }

  // The task in state is the last source for its evidence on eviction, and for a changed commit on undo.
  preserve(said: SavedTurn) {
    try {
      const stored = this.#day(dayOf(said.at)).find(row => row.task?.id === said.task.id)?.task;
      return JSON.stringify(stored) === JSON.stringify(said.task) || this.keep(said);
    } catch (error) {
      console.error("Dou could not preserve the task's archive:", error);
      return false;
    }
  }

  // An exchange or notice by the ID the apps show it under.
  find(id: string) {
    for (const day of this.days()) {
      const entry = this.#day(day).find(row => (row.notice ?? row.id) === id);
      if (entry) return entry;
    }
  }

  task(id: number): SavedTurn | undefined {
    for (const day of this.days()) {
      const entry = this.#day(day).find(row => row.task?.id === id);
      if (entry?.task) return { ...entry, task: entry.task };
    }
  }

  #dayText(day: string) {
    const file = join(this.#directory, day + ".jsonl");
    return existsSync(file) ? readFileSync(file, "utf8") : "";
  }

  // Task IDs survive eviction and restart. A task's newer snapshot (after an undo, say) takes its earlier line's place.
  // Old lines keep their existing IDs.
  #day(day: string, text = this.#dayText(day)) {
    const rows = new Map<string, ArchiveRow>();
    for (const [index, line] of text.split("\n").filter(Boolean).entries()) {
      try {
        const said: Said = JSON.parse(line);
        const id = said.task ? "t" + said.task.id : `m-${day}-${index}`;
        if (!said.task && Object.hasOwn(this.#cards, id)) said.citations = this.#cards[id]!.citations;
        rows.set(id, { ...said, id });
      } catch { /* Ignore an unreadable line without losing the rest of the day. */ }
    }
    // Before 2026-11-30 an exchange was written once as a plain line and again as its task's snapshot; show the snapshot.
    const tasks = [...rows.values()].filter(row => row.task);
    const shown = (row: ArchiveRow) => row.task || !tasks.some(task =>
      (task as { replaces?: string }).replaces === row.id || task.at === row.at && task.prompt === row.prompt);
    return [...rows.values()].filter(shown).sort((a, b) => a.at - b.at);
  }

  // Every turn of these days, newest first, with which of the words it holds.
  *#turns(days: readonly string[], words: readonly string[]) {
    for (const date of days) {
      for (const said of this.#day(date).reverse()) {
        const parts = inputsOf(said);
        const held = wordsHeld(words, parts.map(p => p.text).join("\n"), said.reply, said.task?.files ?? [],
          said.task?.citations ?? said.citations ?? []);
        yield { said, parts, held, id: `${date}/${said.id}` };
      }
    }
  }

  // A search gives the several names a thing may have gone by, so a turn need not hold them all (2026-12-20: 「塔了布 塔勒布 塔布」
  // found nothing). The turns that hold the most of the words come first.
  #matches(days: readonly string[], words: readonly string[]) {
    const turns = this.#turns(days, words);
    return words.length ? [...turns].filter(turn => turn.held.length).sort((a, b) => b.held.length - a.held.length) : turns;
  }

  recall(args: { words?: unknown; day?: unknown; before?: unknown; filesOn?: unknown }) {
    const words = typeof args.words === "string" ? [...new Set(args.words.toLowerCase().split(/\s+/u).filter(Boolean))] : [];
    const day = typeof args.day === "string" ? args.day.trim() : "";
    const filesOn = args.filesOn;
    if (filesOn !== undefined && (typeof filesOn !== "string" || !/^\d{4}-\d\d-\d\d$/u.test(filesOn) || day)) {
      throw new Error("give --files-on YYYY-MM-DD for uploads, or --day YYYY-MM-DD for conversations");
    }
    if ((args.words !== undefined && typeof args.words !== "string") || (args.day !== undefined && typeof args.day !== "string") || (day && !/^\d{4}-\d\d-\d\d$/u.test(day))) {
      throw new Error("invalid recall arguments: give words, a day as YYYY-MM-DD, both, or neither for recent turns");
    }
    const before = typeof args.before === "string" && /^(\d{4}-\d\d-\d\d)\/(t\d+|m-\d{4}-\d\d-\d\d-\d+)$/u.exec(args.before);
    if (args.before !== undefined && (!before || (day && before[1] !== day))) throw new Error("invalid recall cursor");
    const found: object[] = [];
    let bytes = 0;
    let last = "";
    let reached = !before, whole = false;
    for (const { said, parts, held, id } of this.#matches(day ? [day] : this.days(), words)) {
      if (!reached) {
        reached = id === before[0];
        continue;
      }
      const attachments = said.task?.files ?? [];
      const files = filesOn ? attachments.filter(file => !file.source?.quoted && dayOf(file.source?.at ?? said.at) === filesOn) : attachments;
      if (filesOn && !files.length) continue;
      // Turns holding every word are a page of their own: the lesser ones would only fill it up behind them.
      if (found.length === maxRecalled || whole && held.length < words.length) return { turns: found, more: true, next: last };
      whole = words.length > 0 && held.length === words.length;
      const citations = said.task?.citations ?? said.citations ?? [];
      const daysAgo = Math.floor((Date.parse(dayOf(Date.now())) - Date.parse(dayOf(said.at))) / 86_400_000);
      const turn = {
        time: when(said.at, 0),
        ago: daysAgo === 0 ? "today" : daysAgo === 1 ? "yesterday" : `${daysAgo} days ago`,
        user: recalledWords(parts, words),
        dou: excerpt(said.reply, said.reply.toLowerCase(), words),
        ...(files.length ? { files: files.slice(0, maxFiles) } : {}),
        ...(files.length > maxFiles ? { moreFiles: files.length - maxFiles } : {}),
        entrance: said.entrance,
        ...(held.length < words.length ? { onlyWords: held } : {}),
        ...(said.task ? { task: said.task.id, status: said.task.status } : {}),
        ...(said.task || citations.length ? {
          citations: citations.map(({ path, line, quote }) => ({ path, line, quote })), links: said.task?.links ?? [],
        } : {}),
      };
      const size = Buffer.byteLength(JSON.stringify(turn)) + 1;
      if (found.length && bytes + size > memoryPageBytes) return { turns: found, more: true, next: last };
      found.push(turn);
      bytes += size;
      last = id;
    }
    if (!reached) throw new Error("recall cursor no longer exists; repeat the search");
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
  entries(day?: string): ArchiveRow[] {
    if (day && !/^\d{4}-\d\d-\d\d$/u.test(day)) return [];
    return (day ? [day] : this.days().reverse()).flatMap(date => this.#day(date))
      .filter(said => !said.quiet && (said.task || (said.at && said.reply && said.reply !== movingStub && !isSilentReply(said.reply))));
  }

  // The cursor pins the day file's length, so a message or undo appended between pages cannot shift them.
  digest(rawDay?: unknown, after?: unknown) {
    const cursor = typeof after === "string" && /^(\d{4}-\d\d-\d\d)\/(\d+)\/(\d+)\/(\d+)$/u.exec(after);
    if (after !== undefined && !cursor) throw new Error("invalid digest cursor");
    if (rawDay !== undefined && typeof rawDay !== "string") throw new Error("invalid day: expected YYYY-MM-DD");
    const day = rawDay?.trim() || (cursor ? cursor[1]! : dayOf(Date.now()));
    if (!/^\d{4}-\d\d-\d\d$/u.test(day)) throw new Error("invalid day: expected YYYY-MM-DD");
    if (cursor && cursor[1] !== day) throw new Error("digest cursor belongs to a different day");
    const text = this.#dayText(day);
    const end = cursor ? Number(cursor[2]) : text.length;
    if (end > text.length) throw new Error("digest archive changed; read the day again");
    const rows = this.#day(day, text.slice(0, end)).flatMap(digestInputs).sort((a, b) => a.at - b.at);
    const first = cursor ? Number(cursor[3]) : 0;
    if (cursor && first >= rows.length) throw new Error("digest cursor no longer exists; read the day again");
    let offset = cursor ? Number(cursor[4]) : 0;
    const turns: { time: string; user: string; dou: string; continued?: boolean }[] = [];
    const page = (next?: string) => ({ day, count: turns.length, turns, ...(next ? { truncated: true, next } : {}) });
    let bytes = 0;
    for (let i = first; i < rows.length; i++) {
      const fragment = digestFragment(rows[i]!, offset);
      const position = `${day}/${end}/${i}/`;
      if (bytes + fragment.bytes > memoryPageBytes) return page(position + offset);
      turns.push(fragment.turn);
      bytes += fragment.bytes;
      if (fragment.next !== undefined) return page(position + fragment.next);
      offset = 0;
    }
    return page();
  }
}
