import { appendFileSync, createReadStream, mkdirSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";
import type { Citation } from "./workspace.ts";

const keepDays = 14;

export type Entry = { time: string; task: number; kind: string } & Record<string, unknown>;

export type ArchivedCitationTurn = { task: number; started: number; prompt: string; promptTime?: string; text: string; citations: Citation[] };
type Attempt = ArchivedCitationTurn & {
  fixedLines: boolean; step: number; calls: { name: string; arguments: string }[]; bridges: number;
};

// Old dou-tool printed one JSON line per successful call. Attribute each line to its literal
// arguments only when the entire shell command consists of those calls, in the same order.
const literal = /(?:'[^'\r\n]*'|"(?:[^"\\$`\r\n]|\\["\\$`])*"|[\p{L}\p{N}._/@:+,%=-]+)/u.source;
const citeCommand = new RegExp(`dou-tool[ \\t]+cite[ \\t]+(${literal})[ \\t]+(${literal})`, "uy");
const unquote = (word: string) => word.startsWith('"') ? word.slice(1, -1).replace(/\\(["\\$`])/gu, "$1") :
  word.startsWith("'") ? word.slice(1, -1) : word;

function citedBy(command: unknown, result: string, count: number): Citation[] | undefined {
  if (typeof command !== "string" || !count || count > 8) return;
  const output = JSON.parse(result);
  if (output.exit_code !== 0 || output.stderr || output.signal || output.truncated || output.timed_out ||
      typeof output.stdout !== "string" || !output.stdout.endsWith("\n")) return;
  const lines = output.stdout.slice(0, -1).split("\n");
  if (lines.length !== count) return;
  // A literal leading cd only sets the shell directory. The bridge always resolves
  // the subsequent arguments at the task's workspace root.
  const shell = command.trim().replace(/^cd[ \t]+(?:~\/|\/)[\p{L}\p{N}._/-]+[ \t]+&&[ \t]*/u, "");
  const citations: Citation[] = [];
  let pos = 0;
  for (const line of lines) {
    if (pos) {
      const separator = /^[ \t]*(?:&&|;|\n)[ \t\n]*/u.exec(shell.slice(pos));
      if (!separator) return;
      pos += separator[0].length;
    }
    citeCommand.lastIndex = pos;
    const match = citeCommand.exec(shell);
    if (!match) return;
    pos = citeCommand.lastIndex;
    const path = unquote(match[1]!), quote = unquote(match[2]!);
    if (!path || !quote || path.startsWith("--") || quote.startsWith("--") ||
        path.split("/").some(part => !part || part === "." || part === "..")) return;
    const c = JSON.parse(line);
    if (c.path !== path || c.quote !== quote || !Number.isSafeInteger(c.line) || c.line < 1) return;
    citations.push({ path, line: c.line, quote });
  }
  if (pos === shell.length) return citations;
}

function initialPrompt(entry: Entry) {
  if (!Array.isArray(entry.messages)) return;
  const user = entry.messages.at(-1);
  if (user?.role !== "user") return;
  const body = Array.isArray(user.content) ? user.content.find(p => p?.type === "text")?.text : user.content;
  if (typeof body !== "string") return;
  const message = body.replace(/^（Still running in the background, as data: \[[^\r\n]*\]）\n/u, "");
  const stamp = /^\[((?:\d{4} 年 )?\d{1,2} 月 \d{1,2} 日 周[日一二三四五六] \d\d:\d\d)\] /u.exec(message);
  const content = message.slice(stamp?.[0].length ?? 0);
  const prompt = content.split("\n\n（The program adds what follows to every message; the user did not write it.）", 1)[0];
  // end.prompt kept only 200 UTF-16 code units. Never match a truncated prefix.
  if (!prompt || prompt.length >= 200) return;
  // The program's own preamble and bare stamped input identify the original append-only
  // cite recorder. Both prompt features changed together in 2a9bf2d, before 5ab788c
  // introduced relocating earlier lines. Never use text from the notebook as this marker.
  const system = entry.messages[0];
  const preamble = system?.role === "system" && typeof system.content === "string" ? system.content.split("\nRegistered peer harnesses:", 2) : [];
  const fixedLines = !!stamp && prompt === content && preamble.length === 2 &&
    preamble[0]!.includes("so say in one sentence what you changed and leave out git steps.\n");
  return { prompt, promptTime: stamp?.[1], fixedLines };
}

function advance(attempt: Attempt, entry: Entry): boolean {
  if (entry.kind === "join" || (entry.error !== undefined && entry.kind !== "tool")) return false;
  if (entry.kind === "model") {
    if (attempt.calls.length || attempt.bridges || attempt.text || entry.step !== attempt.step + 1 ||
        !Array.isArray(entry.calls) || typeof entry.content !== "string") return false;
    attempt.step++;
    attempt.calls = entry.calls.map(call => call.function);
    if (!attempt.calls.length) attempt.text = entry.content.trim();
  } else if (entry.kind === "bridge" && entry.action === "cite") {
    if (attempt.calls[0]?.name !== "exec") return false;
    attempt.bridges++;
  } else if (entry.kind === "tool") {
    const call = attempt.calls.shift();
    if (!call || entry.step !== attempt.step || entry.name !== call.name ||
        entry.arguments !== call.arguments) return false;
    if (entry.error !== undefined) {
      // An earlier failed lookup did not record or retry a citation.
      const command = call.name === "exec" && JSON.parse(call.arguments).command;
      return !attempt.bridges && !attempt.citations.length && typeof command === "string" && !/cite/u.test(command);
    }
    if (typeof entry.result !== "string") return false;
    if (attempt.bridges) {
      const found = citedBy(JSON.parse(call.arguments).command, entry.result, attempt.bridges);
      if (!found) return false;
      for (const c of found) {
        // One old recorder kept the first quote per line, another refreshed the last
        // location per quote. Their shared subset must agree on both.
        if (attempt.citations.some(previous => previous.path === c.path &&
              (previous.line === c.line || previous.quote === c.quote))) return false;
        attempt.citations.push(c);
      }
      attempt.bridges = 0;
    }
  }
  return true;
}

const day = (time: number) => {
  const date = new Date(time);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}.jsonl`;
};

// Every model call and tool call of every task, in full, one JSON line each, a file per day under the workspace's private
// state. It is what /trace shows and what tuning reads; it is kept for two weeks and never sent anywhere. A trace that
// cannot be written must not stop the agent: the first failure goes to the host log and tracing stops.
export class Trace {
  readonly #directory: string;
  #today = "";
  #failed = false;

  constructor(state: string) {
    this.#directory = join(state, "trace");
    try {
      mkdirSync(this.#directory, { recursive: true, mode: 0o700 });
    } catch (error) {
      this.#fail(error);
    }
  }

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
      const today = day(Date.now());
      if (today !== this.#today) {
        this.#today = today;
        const oldest = day(Date.now() - keepDays * 86_400_000);
        for (const name of this.#files()) if (name < oldest) rmSync(join(this.#directory, name), { force: true });
      }
      appendFileSync(join(this.#directory, today), JSON.stringify({ time: new Date().toISOString(), ...entry }) + "\n", { mode: 0o600 });
    } catch (error) {
      this.#fail(error);
    }
  }

  // Newest day first, parsing only this task's lines, back to the day its first attempt started.
  read(task: number): Entry[] {
    const mark = `"task":${task},`;
    const found: Entry[] = [];
    for (const name of this.#files().reverse()) {
      const entries = readFileSync(join(this.#directory, name), "utf8").split("\n").flatMap(line => {
        if (!line.includes(mark)) return [];
        try {
          const entry = JSON.parse(line) as Entry;
          return entry.task === task ? [entry] : [];
        } catch {
          return [];
        }
      });
      found.unshift(...entries);
      if (entries.some(entry => entry.kind === "start" && entry.attempt === 1)) break;
    }
    return found;
  }

  // Stream every retained day once. Interleaved tasks have separate tool queues, and a
  // second start disqualifies that ID even if an earlier attempt appeared to finish.
  async archivedCitations(): Promise<ArchivedCitationTurn[]> {
    const seen = new Set<number>(), active = new Map<number, Attempt>(), finished = new Map<number, ArchivedCitationTurn>();
    for (const name of this.#files()) {
      const lines = createInterface({ input: createReadStream(join(this.#directory, name)), crlfDelay: Infinity });
      for await (const line of lines) {
        if (!line) continue;
        let entry: Entry;
        try { entry = JSON.parse(line); } catch {
          // A truncated write may still identify its task in the fixed record header.
          const header = /^\{"time":"[^"]+","task":(\d+),/u.exec(line);
          if (header) {
            const id = Number(header[1]);
            seen.add(id); active.delete(id); finished.delete(id);
          } else active.clear();
          continue;
        }
        if (!entry || !Number.isSafeInteger(entry.task)) { active.clear(); continue; }
        const id = entry.task;
        if (entry.kind === "start") {
          active.delete(id);
          finished.delete(id);
          const input = initialPrompt(entry), started = Date.parse(entry.time);
          if (!seen.has(id) && entry.harness === "dou-sdk" && entry.attempt === 1 && input && Number.isFinite(started)) {
            active.set(id, { task: id, started, ...input, text: "", citations: [], step: 0, calls: [], bridges: 0 });
          }
          seen.add(id);
          continue;
        }
        const attempt = active.get(id);
        if (!attempt) { finished.delete(id); continue; }
        if (entry.kind === "end") {
          const { task, started, prompt, promptTime, text, citations } = attempt;
          if (entry.status === "已完成" && entry.error === undefined && entry.reason === undefined &&
              entry.prompt === prompt && text && entry.resultChars === text.length &&
              !attempt.calls.length && !attempt.bridges && citations.length && entry.citations === citations.length) {
            // Re-citing a changed note could move its earlier excerpts without changing
            // the final count. Only its last receipt still proves the displayed line.
            const lastPerNote = attempt.fixedLines ? citations :
              citations.filter((c, i) => !citations.slice(i + 1).some(later => later.path === c.path));
            finished.set(id, { task, started, prompt, promptTime, text, citations: lastPerNote });
          }
          active.delete(id);
        } else {
          try { if (!advance(attempt, entry)) active.delete(id); } catch { active.delete(id); }
        }
      }
    }
    return [...finished.values()];
  }

  // For an older task, only a successful creation or a replayable sequence of exact edits
  // can establish which change belonged to Dou. Missing evidence leaves the note alone.
  legacyEdits(task: number) {
    const files = new Map<string, (string | { oldText: string; newText: string })[]>();
    let entries: Entry[];
    try { entries = this.read(task); } catch { return files; }
    let sdk = false;
    for (const entry of entries) {
      if (entry.kind === "start") sdk = entry.harness === "dou-sdk";
      if (!sdk || entry.kind !== "tool" || (entry.name !== "edit" && entry.name !== "write") ||
          typeof entry.result !== "string" || typeof entry.arguments !== "string") continue;
      try {
        const { path, created } = JSON.parse(entry.result);
        if (typeof path !== "string") continue;
        const { content, old_text, new_text } = JSON.parse(entry.arguments);
        const ops = files.get(path) ?? [];
        if (entry.name === "write" && created === true && typeof content === "string") ops.push(content);
        else if (entry.name === "edit" && created === false && typeof old_text === "string" && typeof new_text === "string") {
          ops.push({ oldText: old_text, newText: new_text });
        }
        files.set(path, ops);
      } catch { /* An old or partial trace cannot establish what the tool changed. */ }
    }
    return files;
  }
}
