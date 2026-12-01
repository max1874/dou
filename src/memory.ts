import { createHash } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { when } from "./schedule.ts";
import type { ArchivedCitationTurn, Trace } from "./trace.ts";

export type Quote = { from: "dou" | "user"; text: string; images: number };
export type AddedInput = { at: number; offset: number; imageOffset?: number; quote?: Quote };

export type Said = {
  at: number;
  prompt: string;
  reply: string;
  topic?: string;
  entrance?: "app" | "feishu" | "terminal" | "schedule";
  // The same notice key in recent and permanent history.
  notice?: string;
  // A transcript predating structured tasks may still have independently verified source cards.
  citations?: { path: string; line: number; quote: string }[];
  // A uniquely matched transcript-only line in this day's file that this snapshot supersedes.
  replaces?: string;
  // The task's own words and evidence for the apps. The transcript above also tells the model
  // what happened (stopped, changes committed, etc.). Older records contain only the transcript.
  task?: {
    id: number; status: string; prompt: string; words?: string; text: string; background: boolean; presented?: boolean;
    citations: { path: string; line: number; quote: string; source?: string }[];
    images?: string[];
    links?: { url: string; title: string }[];
    files?: { name: string; size: number; path: string; textPath?: string; source?: { message?: string; at?: number; quoted?: true } }[];
    quote?: Quote; additions?: AddedInput[];
    changes: string[]; commit: string; revision?: string; originals?: string; originalPaths?: string[]; noteWrites?: Record<string, string>;
  };
};
type ArchiveOrigin = Pick<Said, "entrance" | "notice">;
export type OriginReceipt = { at: number; origin: ArchiveOrigin; matches: (row: Said) => boolean };
export type SavedTurn = Said & { task: NonNullable<Said["task"]> };
type ArchiveRow = Said & { id: string };
type RecoveredCards = Record<string, { hash: string; citations: NonNullable<Said["citations"]> }>;

export const changeReceipt = (paths: string[], commit: string) => `（改动了 ${paths.join("、")}，${commit}）`;

export function matchesRecordedReply(reply: string, saved: Said) {
  if (reply === saved.reply) return true;
  const task = saved.task;
  if (task?.status !== "已完成" || !task.changes.length) return false;
  // The old renderer omitted only the commit receipt on a completed task. Keep its action suffix.
  const prefix = task.text + "\n" + changeReceipt(task.changes, task.commit);
  return saved.reply.startsWith(prefix) && reply === task.text + saved.reply.slice(prefix.length);
}

// Some early writers omitted the topic. Count both sides across topics before using a
// missing topic as a wildcard. Repeated snapshots of one task still prove only one identity.
function transcriptLinks(records: ArchiveRow[], retained: ArchiveRow[]) {
  const links = new Map<string, string>();
  const claimed = new Set<string>();
  const groups = new Map<number, { lines: ArchiveRow[]; tasks: ArchiveRow[] }>();
  for (const line of records) {
    if (line.task && line.replaces) {
      links.set(line.id, line.replaces);
      claimed.add(line.replaces);
    }
    if (line.task || line.notice) continue;
    let group = groups.get(line.at);
    if (!group) groups.set(line.at, group = { lines: [], tasks: [] });
    group.lines.push(line);
  }
  for (const record of [...records, ...retained]) {
    if (record.task) groups.get(record.at)?.tasks.push(record);
  }
  for (const { lines, tasks } of groups.values()) {
    if (!tasks.length) continue;
    const candidates = lines.map(line => ({
      line, matches: tasks.filter(t => (line.topic === undefined || line.topic === t.topic) &&
        (!line.entrance || !t.entrance || line.entrance === t.entrance) &&
        t.prompt === line.prompt && matchesRecordedReply(line.reply, t)),
    }));
    for (const { line, matches } of candidates) {
      const task = matches[0];
      if (!task || links.has(task.id) || claimed.has(line.id) || matches.some(t => t.id !== task.id) ||
          candidates.some(c => c.line !== line && c.matches.some(t => t.id === task.id))) continue;
      links.set(task.id, line.id);
    }
  }
  return links;
}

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
// Leave space for the cursor and for exec to JSON-encode stdout in its tool result.
const memoryPageBytes = 20 * 1024;
const beijing = 8 * 3600_000;
const movingStub = "（这件事转到后台接着做，做完再说）";
export const dayOf = (time: number) => new Date(time + beijing).toISOString().slice(0, 10);
const transcriptHash = (r: Said) => createHash("sha256").update(JSON.stringify([r.at, r.topic, r.prompt, r.reply])).digest("hex");

function saveSupplement(file: string, value: object) {
  const temporary = file + ".tmp";
  writeFileSync(temporary, JSON.stringify(value), { mode: 0o600, flush: true });
  renameSync(temporary, file);
}

// History searches only what was kept with the exchange. A later note edit cannot create a match.
export function matchesHistory(words: readonly string[], prompt: string, reply: string,
  files: readonly { name: string }[], citations: readonly { quote: string }[]) {
  if (!words.length) return true;
  const text = [prompt, reply, ...files.map(f => f.name), ...citations.map(c => c.quote)].join("\n").toLowerCase();
  return words.every(word => text.includes(word));
}

// Keep the original spelling and context on both sides of each hit. Distant words
// in the same message get separate passages, adjacent words share one.
function excerpt(text: string, lower: string, words: string[]) {
  if (text.length <= maxTextChars) return text;
  const phrase = words.join(" ");
  const together = phrase ? lower.indexOf(phrase) : -1;
  const hits = together >= 0 ? [[together, phrase.length]] : words.flatMap(word => {
    const at = lower.indexOf(word);
    return at < 0 ? [] : [[at, word.length]];
  }).sort((a, b) => a[0] - b[0]);
  if (!hits.length) hits.push([0, 0]);

  // Some letters, e.g. İ, gain a code unit when lowercased. Convert passage
  // boundaries back to offsets in the original only when the lengths differ.
  const offsets: number[] = [];
  if (lower.length !== text.length) {
    let source = 0;
    for (const char of text) {
      for (let n = char.toLowerCase().length; n > 0; n--) offsets.push(source);
      source += char.length;
    }
    offsets.push(source);
  }
  const boundary = (offset: number) => {
    const i = offsets[offset] ?? offset;
    return i > 0 && /[\uDC00-\uDFFF]/u.test(text.charAt(i)) ? i - 1 : i;
  };
  const hitChars = hits.reduce((n, [, length]) => n + length, 0);
  const context = words.length ? Math.max(0, Math.min(448, Math.floor((maxTextChars - hitChars) / hits.length) - 2)) : maxTextChars;
  const parts: string[] = [];
  let end = 0, remaining = maxTextChars;
  for (const [at, length] of hits) {
    const width = Math.min(remaining, length + context);
    const start = Math.max(0, Math.min(lower.length - width, at - Math.floor(context / 2)));
    const next = boundary(Math.min(lower.length, start + width));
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

// A single exchange can exceed the shell's output limit. Cut it only between
// Unicode characters and keep each fragment attributed to its original speaker.
function digestFragment({ at, prompt, reply, task }: Said, offset: number) {
  const length = prompt.length + reply.length;
  if (offset && offset >= length) throw new Error("digest cursor is past the end of the turn; read the day again");
  const time = when(at, 0);
  let end = Math.min(length, offset + memoryPageBytes);
  for (;;) {
    const unit = end < prompt.length ? prompt.charCodeAt(end) : reply.charCodeAt(end - prompt.length);
    if (end !== prompt.length && unit >= 0xdc00 && unit <= 0xdfff) end--;
    const turn = { time, user: prompt.slice(offset, end),
      dou: reply.slice(Math.max(0, offset - prompt.length), Math.max(0, end - prompt.length)),
      ...(!offset && task?.files?.length ? { task: task.id, fileCount: task.files.length } : {}),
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
  readonly #cardsFile: string;
  #cards?: RecoveredCards;
  readonly #originsFile: string;
  #origins?: Record<string, ArchiveOrigin & { hash: string }> = {};
  // Whether this state kept nothing yet, so what it already holds can be written down once.
  readonly empty: boolean;

  constructor(state: string) {
    this.#directory = join(state, "memory");
    this.empty = !existsSync(this.#directory);
    mkdirSync(this.#directory, { recursive: true, mode: 0o700 });
    this.#cardsFile = join(this.#directory, "legacy-source-cards.json");
    this.#originsFile = join(this.#directory, "legacy-entrances.json");
    if (existsSync(this.#originsFile)) {
      try { this.#origins = JSON.parse(readFileSync(this.#originsFile, "utf8")); }
      catch (error) {
        this.#origins = undefined;
        console.error("Could not read older conversation entrances:", error);
      }
    }
    if (existsSync(this.#cardsFile)) {
      try { this.#cards = JSON.parse(readFileSync(this.#cardsFile, "utf8")); }
      catch (error) {
        this.#cards = {};
        console.error("Could not read older source cards:", error);
      }
    }
  }

  // Old day files are append-only and digest cursors contain byte offsets. Keep the
  // recovered cards beside them, bound to the original row's ID and complete contents.
  async recoverSourceCards(trace: Trace, retained: readonly { id: number }[]) {
    if (this.#cards) return;
    const cards: RecoveredCards = {};
    const candidates = this.empty ? [] : await trace.archivedCitations();
    if (candidates.length) {
      const prompts = new Set(candidates.map(t => t.prompt));
      const known = new Set(retained.map(t => t.id));
      const rows = this.days().flatMap(day => this.entries(day).filter(row => {
        if (row.task) known.add(row.task.id);
        return prompts.has(row.prompt);
      }));
      const matches = new Map<string, ArchivedCitationTurn[]>();
      for (const turn of candidates) {
        const same = rows.filter(r => r.prompt === turn.prompt && (r.reply === turn.text ||
          (r.reply.startsWith(turn.text) && /^\n（这次[^\n]+）$/u.test(r.reply.slice(turn.text.length)))));
        if (same.length !== 1) continue;
        const row = same[0]!;
        if (row.at > turn.started || (turn.promptTime ? when(row.at, turn.started) !== turn.promptTime : turn.started - row.at >= 60_000)) continue;
        const prior = matches.get(row.id);
        if (prior) prior.push(turn);
        else matches.set(row.id, [turn]);
      }
      for (const row of rows) {
        const turns = matches.get(row.id);
        if (row.task || turns?.length !== 1 || known.has(turns[0]!.task)) continue;
        cards[row.id] = { hash: transcriptHash(row), citations: turns[0]!.citations };
      }
    }
    saveSupplement(this.#cardsFile, cards);
    this.#cards = cards;
  }

  // Use surviving runtime receipts in both app history and recall. Never rewrite an old transcript.
  identifyOrigins(receipts: OriginReceipt[]) {
    if (!this.#origins || !receipts.length) return;
    // The old scheduler sampled its clock again when archiving. A nearby identical
    // exchange could be the real one, even if another happens to match the exact millisecond.
    const days = new Set(receipts.flatMap(r => [dayOf(r.at - 3000), dayOf(r.at), dayOf(r.at + 3000)]));
    const rows = [...days].flatMap(day => this.entries(day));
    const origins = { ...this.#origins };
    let changed = false;
    for (const receipt of receipts) {
      const matches = rows.filter(row => Math.abs(row.at - receipt.at) <= 3000 && receipt.matches(row));
      if (matches.length !== 1) continue;
      const row = matches[0]!;
      if (row.at !== receipt.at || row.task || row.entrance || row.notice) continue;
      if (receipts.some(other => other !== receipt && Math.abs(other.at - row.at) <= 3000 && other.matches(row))) continue;
      origins[row.id] = { hash: transcriptHash(row), ...receipt.origin };
      changed = true;
    }
    if (!changed) return;
    saveSupplement(this.#originsFile, origins);
    this.#origins = origins;
  }

  keep(said: Said, previous?: Said) {
    try {
      const prior = previous ? JSON.stringify(previous) + "\n" : "";
      appendFileSync(join(this.#directory, dayOf(said.at) + ".jsonl"), prior + JSON.stringify(said) + "\n", { mode: 0o600 });
      for (const row of [previous, said]) {
        for (const name of row?.task?.images ?? []) this.#imageNames?.add(name);
      }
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

  // The task in state is the last source for its evidence on eviction, and for a changed commit
  // on undo. Keep its original receipt if undo changes a task before its first structured
  // snapshot. Readers can then check its identity against every other task on that day.
  preserve(said: SavedTurn, previous: SavedTurn = said) {
    try {
      const rows = this.#day(dayOf(said.at));
      const stored = rows.find(row => row.task?.id === said.task.id)?.task;
      if (stored) {
        if (stored.status === said.task.status && stored.commit === said.task.commit && stored.revision === said.task.revision &&
            stored.presented === said.task.presented && (said.task.words === undefined || stored.words === said.task.words) &&
            (!said.task.additions || JSON.stringify(stored.additions) === JSON.stringify(said.task.additions)) &&
            (!said.task.images?.length || (stored.images?.length === said.task.images.length &&
              said.task.images.every((image, index) => stored.images?.[index] === image))) &&
            (!said.task.files?.length || stored.files?.length === said.task.files.length)) return true;
        // The prior line already holds any explicit replacement. A link derived by a
        // reader may become ambiguous as other retained tasks enter the archive.
        return this.keep({ ...said, replaces: undefined });
      }
      return this.keep(said, previous !== said ? previous : undefined);
    } catch (error) {
      console.error("Dou could not preserve the task's archive:", error);
      return false;
    }
  }

  task(id: number): SavedTurn | undefined {
    for (const day of this.days()) {
      const entry = this.#day(day).find(row => row.task?.id === id);
      if (entry?.task) return { ...entry, task: entry.task };
    }
  }

  keepUndo(said: Said) {
    return this.#day(dayOf(said.at)).some(r => r.at === said.at && r.prompt === said.prompt &&
      r.reply === said.reply && r.topic === said.topic) || this.keep(said);
  }

  #dayText(day: string) {
    const file = join(this.#directory, day + ".jsonl");
    return existsSync(file) ? readFileSync(file, "utf8") : "";
  }

  // Task IDs survive eviction and restart. If recovery appended a newer outcome for the same
  // task, every reader gets it once. Old lines keep their existing IDs.
  #day(day: string, text = this.#dayText(day), retained: readonly SavedTurn[] = []) {
    const records: ArchiveRow[] = [];
    const lines = text.split("\n").filter(Boolean);
    for (const [index, line] of lines.entries()) {
      try {
        const said: Said = JSON.parse(line);
        const id = said.task ? "t" + said.task.id : `m-${day}-${index}`;
        const origin = !said.task && this.#origins?.[id];
        if (!said.entrance && !said.notice && origin && origin.hash === transcriptHash(said)) {
          said.entrance = origin.entrance;
          said.notice = origin.notice;
        }
        const saved = !said.task && this.#cards?.[id];
        if (saved && saved.hash === transcriptHash(said)) said.citations = saved.citations;
        records.push({ ...said, id });
      } catch { /* Ignore an unreadable line without losing the rest of the day. */ }
    }
    const live = retained.filter(t => dayOf(t.at) === day).map(t => ({ ...t, id: "t" + t.task.id }));
    const links = transcriptLinks(records, live);
    const latest = new Map<string, ArchiveRow>(live.map(t => [t.id, t]));
    for (const row of records) if (row.task) latest.set(row.id, row);
    const replacement = new Map([...links].map(([id, original]) => [original, id]));
    const rows = new Map<string, ArchiveRow>();
    for (const record of records) {
      const id = replacement.get(record.id) ?? record.id;
      if (rows.has(id)) continue;
      const row = latest.get(id) ?? record;
      const replaces = links.get(id);
      rows.set(id, replaces ? { ...row, replaces } : row);
    }
    return [...rows.values()].sort((a, b) => a.at - b.at);
  }

  recall(args: { words?: unknown; day?: unknown; before?: unknown; filesOn?: unknown }, retained: readonly SavedTurn[] = []) {
    const words = typeof args.words === "string" ? [...new Set(args.words.toLowerCase().split(/\s+/u).filter(Boolean))] : [];
    const day = typeof args.day === "string" ? args.day.trim() : "";
    const filesOn = args.filesOn;
    if (filesOn !== undefined && (typeof filesOn !== "string" || !/^\d{4}-\d\d-\d\d$/u.test(filesOn) || day)) {
      throw new Error("give --files-on YYYY-MM-DD for uploads, or --day YYYY-MM-DD for conversations");
    }
    if ((args.words !== undefined && typeof args.words !== "string") || (args.day !== undefined && typeof args.day !== "string") || (day && !/^\d{4}-\d\d-\d\d$/u.test(day))) {
      throw new Error("invalid recall arguments: give words, a day as YYYY-MM-DD, both, or neither for recent turns");
    }
    const before = typeof args.before === "string" && /^(\d{4}-\d\d-\d\d)\/(t\d+|m-\d{4}-\d\d-\d\d-\d+)(?:\/([1-9]\d*))?$/u.exec(args.before);
    if (args.before !== undefined && (!before || (day && before[1] !== day))) throw new Error("invalid recall cursor");
    const found: object[] = [];
    let bytes = 0;
    let last = "";
    for (const date of day ? [day] : this.days()) {
      if (before && date > before[1]) continue;
      const rows = this.#day(date, undefined, retained).reverse();
      let start = 0;
      if (before && date === before[1]) {
        const index = rows.findIndex(row => row.id === before[2] || row.replaces === before[2]);
        if (index < 0) throw new Error("recall cursor no longer exists; repeat the search");
        start = before[3] ? index : index + 1;
      }
      for (const said of rows.slice(start)) {
        const attachments = said.task?.files ?? [];
        const files = filesOn ? attachments.filter(file => !file.source?.quoted && dayOf(file.source?.at ?? said.at) === filesOn) : attachments;
        if (filesOn && !files.length) continue;
        const citations = said.task?.citations ?? said.citations ?? [];
        if (!matchesHistory(words, said.prompt, said.reply, files, citations)) continue;
        if (found.length === maxRecalled) return { turns: found, more: true, next: last };
        const position = `${date}/${said.id}`;
        const offset = before && before[3] && date === before[1] && said.id === before[2] ? Number(before[3]) : 0;
        if (offset && offset >= files.length) throw new Error("invalid recall attachment offset");
        const daysAgo = Math.floor((Date.parse(dayOf(Date.now())) - Date.parse(dayOf(said.at))) / 86_400_000);
        const turn = {
          time: when(said.at, 0),
          ago: daysAgo === 0 ? "today" : daysAgo === 1 ? "yesterday" : `${daysAgo} days ago`,
          user: excerpt(said.prompt, said.prompt.toLowerCase(), words),
          dou: excerpt(said.reply, said.reply.toLowerCase(), words),
          ...(files.length ? { files: files.slice(offset) } : {}),
          entrance: said.entrance,
          ...(said.task ? { task: said.task.id, status: said.task.status } : {}),
          ...(said.task || citations.length ? {
            citations: citations.map(({ path, line, quote }) => ({ path, line, quote })), links: said.task?.links ?? [],
          } : {}),
        };
        let size = Buffer.byteLength(JSON.stringify(turn)) + 1;
        if (found.length && bytes + size > memoryPageBytes) return { turns: found, more: true, next: last };
        // Keep complete file references together. Resume within a large batch at its next file.
        if (size > memoryPageBytes && turn.citations && turn.links) {
          const { citations, links, files: remaining } = turn;
          turn.citations = [];
          turn.links = [];
          if (remaining) turn.files = [];
          size = Buffer.byteLength(JSON.stringify(turn)) + 128;
          const fits = (item: unknown) => {
            const cost = Buffer.byteLength(JSON.stringify(item)) + 1;
            if (size + cost > memoryPageBytes) return false;
            size += cost;
            return true;
          };
          // Advance the file cursor and keep matching evidence before filling the rest of this page.
          if (remaining?.length && !fits(remaining[0])) throw new Error("recall attachment exceeds the page size");
          const matched = new Set(citations.filter(c => words.some(w => c.quote.toLowerCase().includes(w))).filter(fits));
          const nextFile = remaining?.findIndex((file, i) => i > 0 && !fits(file)) ?? -1;
          if (remaining) turn.files = nextFile < 0 ? remaining : remaining.slice(0, nextFile);
          turn.citations = citations.filter(c => matched.has(c) || fits(c));
          turn.links = links.filter(fits);
          Object.assign(turn, { omittedCitations: citations.length - turn.citations.length, omittedLinks: links.length - turn.links.length });
          if (nextFile >= 0) {
            return { turns: [...found, turn], more: true, next: `${position}/${offset + nextFile}` };
          }
        }
        found.push(turn);
        bytes += size;
        last = position;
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
  entries(day?: string, retained: readonly SavedTurn[] = []): (Said & { id: string })[] {
    if (day && !/^\d{4}-\d\d-\d\d$/u.test(day)) return [];
    return (day ? [day] : this.days().reverse()).flatMap(date => this.#day(date, undefined, retained))
      .filter(said => said.task || (said.at && said.reply && said.reply !== movingStub && !/^`?NO_ALERT`?\b/u.test(said.reply.trim())));
  }

  // Pin the end of the append-only day file. Later turns and undo receipts can
  // change a turn's position or text between pages, even after midnight.
  digest(rawDay?: unknown, after?: unknown) {
    const cursor = typeof after === "string" && /^(\d{4}-\d\d-\d\d)\/(\d+)\/(\d+)\/(\d+)$/u.exec(after);
    if (after !== undefined && !cursor) throw new Error("invalid digest cursor");
    if (rawDay !== undefined && typeof rawDay !== "string") throw new Error("invalid day: expected YYYY-MM-DD");
    const day = rawDay?.trim() || (cursor ? cursor[1]! : dayOf(Date.now()));
    if (!/^\d{4}-\d\d-\d\d$/u.test(day)) throw new Error("invalid day: expected YYYY-MM-DD");
    if (cursor && cursor[1] !== day) throw new Error("digest cursor belongs to a different day");
    const text = this.#dayText(day);
    const through = cursor ? Number(cursor[2]) : text.length;
    if (through > text.length) throw new Error("digest archive changed; read the day again");
    const rows = this.#day(day, text.slice(0, through));
    const first = cursor ? Number(cursor[3]) : 0;
    if (cursor && first >= rows.length) throw new Error("digest cursor no longer exists; read the day again");
    let offset = cursor ? Number(cursor[4]) : 0;
    const turns: { time: string; user: string; dou: string; continued?: boolean }[] = [];
    const page = (next?: string) => ({ day, count: turns.length, turns, ...(next ? { truncated: true, next } : {}) });
    let bytes = 0;
    for (let i = first; i < rows.length; i++) {
      const fragment = digestFragment(rows[i]!, offset);
      const position = `${day}/${through}/${i}/`;
      if (bytes + fragment.bytes > memoryPageBytes) return page(position + offset);
      turns.push(fragment.turn);
      bytes += fragment.bytes;
      if (fragment.next !== undefined) return page(position + fragment.next);
      offset = 0;
    }
    return page();
  }
}
