import { execFile } from "node:child_process";
import { constants } from "node:fs";
import { lstat, mkdir, open, readdir, realpath, rename, rm, stat, writeFile } from "node:fs/promises";
import type { BigIntStats } from "node:fs";
import { extname, isAbsolute, join, relative } from "node:path";
import { errorMessage } from "./model.ts";
import type { Tool } from "./model.ts";
import { next, parseSchedule, scheduleNote, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";

export const roots = ["AGENTS.md", "INDEX.md"] as const;
const pageSize = 4000;
const noteLimit = 4 << 20;
const writeLimit = 256 << 10;
const maxFound = 200;
const maxMatches = 80;

const tool = (name: string, description: string, required: string[], properties: object): Tool =>
  ({ type: "function", function: { name, description, parameters: { type: "object", required, additionalProperties: false, properties } } });
const notePath = { type: "string", description: "Workspace-relative Markdown or text path" };

export const tools = [
  tool("read", "Read a note or directory index. An optional literal query returns only the matching lines, with line numbers.", ["path"], {
    path: notePath,
    query: { type: "string", description: "Optional short literal search term" },
    offset: { type: "integer", minimum: 0, description: "Use the preceding result's next_offset with the same path and query" },
  }),
  // Not "find": DeepSeek reserves that name when its web search is declared (HTTP 400, 2026-11-19).
  tool("locate", `List the workspace's notes whose path contains every given word, up to ${maxFound}.`, ["words"], {
    words: { type: "string", description: "Space-separated words that must all appear in the path; case does not matter" },
  }),
  tool("grep", `Search the text of the workspace's notes for a literal phrase; case does not matter. Returns up to ${maxMatches} lines as path:line: text.`, ["phrase"], {
    phrase: { type: "string" },
    under: { type: "string", description: "Optional directory or file to search instead of the whole workspace" },
  }),
  tool("cite", "Record a quotation supporting your answer from a file already read in this turn. The program finds its line and shows it with your answer.", ["path", "quote"], {
    path: notePath,
    quote: { type: "string", description: "Text copied exactly from one line of the file, without the line-number prefix of query results" },
  }),
  tool("write", "Create a new note. Parent directories are created. An existing note is changed with edit, never replaced.", ["path", "content"], {
    path: notePath,
    content: { type: "string", description: "The complete content of the new file" },
  }),
  tool("edit", "Replace one passage of a note already read in this turn. Everything else in the file stays as it is.", ["path", "old_text", "new_text"], {
    path: notePath,
    old_text: { type: "string", description: "Text copied exactly from the file that occurs in it once" },
    new_text: { type: "string" },
  }),
];

export type Citation = { path: string; line: number; quote: string };

export function cited(citations: readonly Citation[]) {
  return citations.map(({ path, line, quote }) => `\n原文 ${path}:${line} 「${quote}」`).join("");
}

function sameFile(left: BigIntStats, right: BigIntStats) {
  return left.dev === right.dev && left.ino === right.ino;
}

const isNote = (name: string) => [".md", ".txt"].includes(extname(name));
const hidden = (name: string) => name.startsWith(".") || name.toLowerCase().endsWith(".noindex") ||
  ["artifacts", "node_modules"].includes(name.toLowerCase());
const missing = (error: unknown) => (error as NodeJS.ErrnoException).code === "ENOENT";

function parts(path: string) {
  const names = path.split("/");
  if (!isNote(path) || /[\\:\x00-\x1f\x7f]/u.test(path) || names.some(name => !name || hidden(name))) {
    throw new Error("use a workspace-relative Markdown or text path outside hidden and artifact directories");
  }
  return names;
}

// Tool arguments come from the model: every field is checked against the type the tool declared.
function read<Shape extends Record<string, "string" | "number">>(tool: string, raw: string, required: Shape, optional: Record<string, "string" | "number"> = {}) {
  let args: Record<string, unknown> | null = null;
  try {
    args = JSON.parse(raw);
  } catch {}
  if (!args || typeof args !== "object" ||
      Object.entries(required).some(([key, type]) => typeof args[key] !== type) ||
      Object.entries(optional).some(([key, type]) => args[key] !== undefined && typeof args[key] !== type)) {
    throw new Error(`invalid ${tool} arguments`);
  }
  return args as { [Key in keyof Shape]: Shape[Key] extends "string" ? string : number } & Record<string, string | number | undefined>;
}

// What a change to the schedule note did, in the words the conversation shows.
function scheduleEvents(before: readonly Job[], after: readonly Job[]) {
  const describe = (job: Job) => `${job.when} · ${job.text}`;
  const old = new Map(before.map(job => [job.key, job]));
  const now = new Map(after.map(job => [job.key, job]));
  return [
    ...after.filter(job => !old.has(job.key)).map(job => "已加定时任务 · " + describe(job)),
    ...after.filter(job => old.has(job.key) && old.get(job.key)!.paused !== job.paused)
      .map(job => (job.paused ? "已暂停定时任务 · " : "已恢复定时任务 · ") + describe(job)),
    ...before.filter(job => !now.has(job.key)).map(job => "已删定时任务 · " + describe(job)),
  ];
}

export class Workspace {
  readonly #root: string;
  readonly #identity: BigIntStats;
  #context = "";
  #last: Promise<unknown> = Promise.resolve();

  private constructor(root: string, identity: BigIntStats) {
    this.#root = root;
    this.#identity = identity;
  }

  static async open(directory: string) {
    const root = await realpath(directory);
    const identity = await stat(root, { bigint: true });
    if (!identity.isDirectory()) throw new Error("工作区必须是目录");
    const workspace = new Workspace(root, identity);
    await workspace.context();
    return workspace;
  }

  // The root files change under a running service (an editor's save, a git pull); a read that lands mid-change keeps the last good copy.
  async context(): Promise<string> {
    try {
      const [rules, index] = await Promise.all(roots.map(path => this.#read(path, 128 << 10)));
      this.#context = "--- Workspace AGENTS.md ---\n" + rules!.text + "\n\n--- Workspace INDEX.md ---\n" + index!.text;
    } catch (error) {
      if (!this.#context) throw error;
    }
    return this.#context;
  }

  // Dispatches a tool call. `seen` holds the files this task has read or written: only those may be cited or edited.
  async use(name: string, raw: string, seen: ReadonlySet<string>): Promise<object> {
    switch (name) {
      case "read": return this.#readNote(raw);
      case "locate": return this.#find(raw);
      case "grep": return this.#grep(raw);
      case "cite": return this.#cite(raw, seen);
      case "write": return this.#write(raw);
      case "edit": return this.#edit(raw, seen);
      default: throw new Error("unknown tool");
    }
  }

  // Changes to notes and to the git index run one at a time, so two tasks cannot interleave on a file or on a commit.
  #serial<Result>(work: () => Promise<Result>) {
    const next = this.#last.then(work);
    this.#last = next.catch(() => {});
    return next;
  }

  async #rooted() {
    if (!sameFile(await lstat(this.#root, { bigint: true }), this.#identity)) throw new Error("workspace changed while in use");
  }

  async #read(path: string, limit: number) {
    const names = parts(path);
    const filePath = join(this.#root, ...names);
    const inspect = async () => {
      await this.#rooted();
      let current = this.#root;
      for (const [index, name] of names.entries()) {
        current = join(current, name);
        const info = await lstat(current, { bigint: true });
        if (index === names.length - 1 ? !info.isFile() : !info.isDirectory()) {
          throw new Error("path is not a regular workspace note");
        }
        if (index === names.length - 1) return info;
      }
      throw new Error("path is not a regular workspace note");
    };
    const before = await inspect();
    const file = await open(filePath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    try {
      const opened = await file.stat({ bigint: true });
      const resolved = relative(this.#root, await realpath(filePath));
      if (!sameFile(before, opened) || !sameFile(await inspect(), opened) ||
          resolved === ".." || resolved.startsWith("../") || isAbsolute(resolved)) {
        throw new Error("note path changed while opening");
      }
      if (opened.size > BigInt(limit)) throw new Error("note is too large");
      const buffer = Buffer.alloc(Number(opened.size) + 1);
      let size = 0;
      while (size < buffer.length) {
        const { bytesRead } = await file.read(buffer, size, buffer.length - size, size);
        if (!bytesRead) break;
        size += bytesRead;
      }
      if (size > limit || size > opened.size) throw new Error("note changed while reading");
      // The path as it is on disk: the filesystem ignores case and git does not.
      return { path: resolved, text: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buffer.subarray(0, size)) };
    } finally {
      await file.close();
    }
  }

  // Creates a note, or with `replace` rewrites an existing one, through a sibling temporary file: a crash leaves the old content or the new.
  async #store(path: string, content: string, replace: boolean) {
    const names = parts(path);
    // These files instruct agents that can run commands; a note's text must not be able to rewrite them through Dou.
    if (/^(agents|claude)\.md$/iu.test(names.at(-1)!)) {
      throw new Error("AGENTS.md and CLAUDE.md are instructions for other agents and cannot be changed here; tell the user what you would change");
    }
    // A job the program cannot read would silently never be sent, so such a schedule is refused before it is written.
    const schedule = names.length === 1 && names[0] === scheduleNote ? parseSchedule(content) : undefined;
    if (schedule?.errors.length) {
      throw new Error(`${scheduleNote} would have lines the program cannot read; keep each job in the note's format: ${schedule.errors.join("; ")}`);
    }
    const before = schedule && replace ? (await this.schedule()).jobs : [];
    await this.#rooted();
    let directory = this.#root;
    for (const name of names.slice(0, -1)) {
      directory = join(directory, name);
      const info = await lstat(directory).catch(error => {
        if (!missing(error)) throw error;
      });
      if (!info) await mkdir(directory);
      else if (!info.isDirectory()) throw new Error("path is not inside a workspace directory");
    }
    const name = names.at(-1)!;
    const info = await lstat(join(directory, name)).catch(error => {
      if (!missing(error)) throw error;
    });
    if (info && !info.isFile()) throw new Error("path is not a regular workspace note");
    if (!info === replace) throw new Error(replace ? "the note no longer exists" : "this note already exists; read it and change it with edit");
    const temporary = join(directory, `.${name}.dou`);
    await rm(temporary, { force: true });
    await writeFile(temporary, content, { flag: "wx", mode: info ? info.mode & 0o777 : 0o644 });
    await rename(temporary, join(directory, name));
    const result = { path: relative(this.#root, await realpath(join(directory, name))), created: !info };
    // The model tells the user when a job will next run from this, instead of working it out itself.
    if (!schedule) return result;
    const now = Date.now();
    return { ...result, events: scheduleEvents(before, schedule.jobs),
      jobs: schedule.jobs.map(job => `${job.when} · ${job.action}：${job.text} → ${job.paused ? "paused" : (time => time ? "next " + when(time, now) : "no further run")(next(job, now))}`) };
  }

  // A change the app asks for on one scheduled job, made by the program on that job's line and committed on its own.
  async changeJob(key: string, change: "pause" | "resume" | "delete") {
    const done = await this.#serial(async () => {
      const text = (await this.#read(scheduleNote, noteLimit)).text;
      const job = parseSchedule(text).jobs.find(job => job.key === key);
      if (!job) throw new Error("这个定时任务已经不在了");
      const lines = text.split("\n");
      const line = lines[job.line - 1]!;
      if (change === "delete") lines.splice(job.line - 1, 1);
      else lines[job.line - 1] = change === "pause"
        ? line.replace(/^([-*]\s+)(?:（停）|\(停\))?\s*/u, "$1（停）")
        : line.replace(/^([-*]\s+)(?:（停）|\(停\))\s*/u, "$1");
      return { line, stored: await this.#store(scheduleNote, lines.join("\n"), true) };
    });
    const verb = { pause: "pause", resume: "resume", delete: "delete" }[change];
    const committed = await this.commit([scheduleNote], `Dou app: ${verb} a scheduled job`, done.line.trim());
    return { events: (done.stored as { events: string[] }).events, commit: committed };
  }

  // The commit just made: its hash after any rebase, the lines it added and removed, and whether it reached the remote.
  async #committed() {
    const rows = (await this.#git("show", "--numstat", "--format=", "HEAD")).split("\n").map(row => row.split("\t"));
    const sum = (column: number) => rows.reduce((total, row) => total + (Number(row[column]) || 0), 0);
    const shared = await this.#shared();
    const unpushed = await this.#push();
    return { hash: await this.#git("rev-parse", "--short", "HEAD"), added: sum(0), removed: sum(1), pushed: shared && !unpushed, unpushed };
  }

  // Undoes a task's commit with a new commit, so the undo can itself be undone. A later change to the same lines makes the
  // revert conflict; it is abandoned and nothing changes.
  revert(hash: string) {
    return this.#serial(async () => {
      if (!await this.#git("diff", "--cached", "--quiet").then(() => true, () => false)) throw new Error("工作区里已有别人暂存的改动");
      try {
        await this.#git("revert", "--no-edit", hash);
      } catch {
        await this.#git("revert", "--abort").catch(() => {});
        throw new Error("这之后同一处又改过，没法直接撤销；在对话里告诉 Dou 要改回什么");
      }
      return this.#committed();
    });
  }

  // A whole note, for an app that shows a cited line in place.
  note(path: string) {
    return this.#read(path, noteLimit);
  }

  // The scheduled jobs, and the lines of the note that are not jobs the program can read. No note means no jobs.
  async schedule() {
    const note = await this.#read(scheduleNote, noteLimit).catch(error => {
      if (!missing(error)) throw error;
    });
    return parseSchedule(note?.text ?? "");
  }

  async *#notes(directory = ""): AsyncGenerator<string> {
    const entries = await readdir(join(this.#root, directory), { withFileTypes: true });
    for (const entry of entries.sort((left, right) => left.name < right.name ? -1 : 1)) {
      if (hidden(entry.name)) continue;
      const path = directory ? directory + "/" + entry.name : entry.name;
      if (entry.isDirectory()) yield* this.#notes(path);
      else if (entry.isFile() && isNote(entry.name)) yield path;
    }
  }

  async #readNote(raw: string) {
    const args = read("read", raw, { path: "string" }, { query: "string", offset: "number" });
    const query = (args.query as string | undefined)?.trim().toLowerCase();
    const offset = (args.offset as number | undefined) ?? 0;
    if (!Number.isSafeInteger(offset) || offset < 0) throw new Error("invalid read arguments");
    const note = await this.#read(args.path, noteLimit);
    let body = note.text;
    if (query) {
      body = body.split("\n").flatMap((line, index) =>
        line.toLowerCase().includes(query) ? [`${index + 1}: ${line}\n`] : []).join("") || "No matching lines.";
    }
    const runes = Array.from(body);
    if (offset > runes.length) throw new Error("offset is past the end of the note");
    const end = Math.min(offset + pageSize, runes.length);
    return { path: note.path, text: runes.slice(offset, end).join(""), ...(end < runes.length ? { next_offset: end } : {}) };
  }

  async #find(raw: string) {
    const words = read("locate", raw, { words: "string" }).words.toLowerCase().split(/\s+/u).filter(Boolean);
    if (!words.length) throw new Error("give at least one word");
    await this.#rooted();
    const paths: string[] = [];
    for await (const path of this.#notes()) {
      if (!words.every(word => path.toLowerCase().includes(word))) continue;
      if (paths.length === maxFound) return { paths, more: true };
      paths.push(path);
    }
    return { paths };
  }

  async #grep(raw: string) {
    const args = read("grep", raw, { phrase: "string" }, { under: "string" });
    const phrase = args.phrase.trim().toLowerCase();
    const under = (args.under as string | undefined)?.replace(/\/+$/u, "");
    if (!phrase) throw new Error("give a phrase to search for");
    await this.#rooted();
    const matches: string[] = [];
    for await (const path of this.#notes()) {
      if (under && path !== under && !path.startsWith(under + "/")) continue;
      // A note that cannot be read as text (too large, not UTF-8, replaced mid-walk) is skipped, as a search would skip it.
      const note = await this.#read(path, noteLimit).catch(() => undefined);
      for (const [index, line] of (note?.text ?? "").split("\n").entries()) {
        if (!line.toLowerCase().includes(phrase)) continue;
        if (matches.length === maxMatches) return { matches, more: true };
        matches.push(`${path}:${index + 1}: ${line.trim().slice(0, 240)}`);
      }
    }
    return { matches };
  }

  async #cite(raw: string, seen: ReadonlySet<string>): Promise<Citation> {
    const { path, quote: text } = read("cite", raw, { path: "string", quote: "string" });
    const quote = text.trim();
    if (!seen.has(path)) throw new Error("read the note before citing it");
    if (!quote || quote.length > 500 || quote.includes("\n")) throw new Error("quote one line of at most 500 characters");
    const lines = (await this.#read(path, noteLimit)).text.split("\n");
    const matches = lines.flatMap((line, index) => line.includes(quote) ? [index + 1] : []);
    if (!matches.length) throw new Error("the quote does not appear in this note; copy it exactly");
    if (matches.length > 1) throw new Error(`the quote appears on ${matches.length} lines; quote more of the line`);
    return { path, line: matches[0]!, quote };
  }

  async #write(raw: string) {
    const { path, content } = read("write", raw, { path: "string", content: "string" });
    if (Buffer.byteLength(content) > writeLimit) throw new Error("content is too large for one note");
    return this.#serial(() => this.#store(path, content, false));
  }

  async #edit(raw: string, seen: ReadonlySet<string>) {
    const { path, old_text, new_text } = read("edit", raw, { path: "string", old_text: "string", new_text: "string" });
    if (!seen.has(path)) throw new Error("read the note before editing it");
    // Read again inside the queue, so the edit applies to the note as it is now, not as the task first saw it.
    return this.#serial(async () => {
      const body = (await this.#read(path, noteLimit)).text;
      const count = old_text ? body.split(old_text).length - 1 : 0;
      if (count !== 1) {
        throw new Error(count ? `old_text occurs ${count} times; include more of the surrounding text` : "old_text does not occur in the note; copy it exactly");
      }
      return this.#store(path, body.replace(old_text, () => new_text), true);
    });
  }

  // Literal pathspecs: a note named `*.md` must not match every note.
  #git(...args: string[]) {
    return new Promise<string>((resolve, reject) =>
      execFile("git", ["--literal-pathspecs", "-C", this.#root, ...args], { timeout: 60_000 }, (error, stdout, stderr) =>
        error ? reject(new Error(stderr.trim().split("\n").at(-1) || error.message)) : resolve(stdout.trim())));
  }

  // Whether the notes are shared through a remote: the other entrance, on another machine, reads them from there.
  #shared() {
    return this.#git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}").then(() => true, () => false);
  }

  // Brings in what was committed elsewhere before a task reads the notes. A pull that cannot fast-forward (local commits, a
  // local change in the way) waits for a later one. Returns why it failed, or nothing.
  pull() {
    return this.#serial(async () => {
      if (await this.#shared()) return this.#git("pull", "--ff-only", "--quiet").then(() => "", errorMessage);
      return "";
    });
  }

  // A push the remote rejects is rebased onto it once; a rebase that stops on a conflict is undone and the commit stays local.
  async #push() {
    if (!await this.#shared()) return "";
    const push = () => this.#git("push", "--quiet").then(() => "", errorMessage);
    if (!await push()) return "";
    try {
      await this.#git("pull", "--rebase", "--quiet");
    } catch (error) {
      return this.#git("rebase", "--abort").then(() => "别处也改了同一段，这次提交先留在本机", () => errorMessage(error));
    }
    return push();
  }

  // Commits a finished task's changes when the workspace is a git repository, so each task is one revertible commit, and
  // pushes it. Returns the commit's short hash and why it could not be pushed, or nothing when nothing was committed.
  commit(paths: readonly string[], subject: string, body: string) {
    const clean = () => this.#git("diff", "--cached", "--quiet").then(() => true, () => false);
    return this.#serial(async () => {
      const inside = await this.#git("rev-parse", "--is-inside-work-tree").catch(error => {
        if (!/not a git repository/iu.test(String(error))) throw error;
      });
      if (inside !== "true") return;
      // Something already staged belongs to another session; committing now would take it along.
      if (!await clean()) throw new Error("工作区里已有别人暂存的改动");
      try {
        await this.#git("add", "--", ...paths);
        if (await clean()) return;
        await this.#git("commit", "--quiet", "--cleanup=verbatim", "--message", subject, "--message", body);
      } catch (error) {
        await this.#git("reset", "--quiet", "--", ...paths).catch(() => {});
        throw error;
      }
      return this.#committed();
    });
  }
}
