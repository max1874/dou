import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { constants, existsSync, realpathSync } from "node:fs";
import { chmod, lstat, mkdir, mkdtemp, open, readdir, realpath, rename, rm, stat, writeFile } from "node:fs/promises";
import type { BigIntStats } from "node:fs";
import { dirname, extname, isAbsolute, join, relative, resolve } from "node:path";
import { errorMessage } from "./harness.ts";
import { jobLabel, jobTitle, next, parseSchedule, scheduleNote, undone, when } from "./schedule.ts";
import type { Done, Job } from "./schedule.ts";

// What every task carries: who the user is and what is still open, and what goes where (Max, 2026-12-23). AGENTS.md is for
// coding agents; it stands in only while the folder has no page about its user.
export const aboutNote = "Me/关于我.md";
const indexNote = "INDEX.md";
// How Dou does what it is asked for again and again: a note for each kind of thing, written by Dou.
export const howtoFolder = "Howto";
const noteLimit = 4 << 20;

export type Citation = { path: string; line: number; quote: string; source?: string };

export function cited(citations: readonly Citation[]) {
  return citations.map(({ path, line, quote }) => `\n原文 ${path}:${line} 「${quote}」`).join("");
}

function sameFile(left: BigIntStats, right: BigIntStats) {
  return left.dev === right.dev && left.ino === right.ino;
}

// Birth time distinguishes a newly allocated file from an old file with a recycled inode.
function fileIdentity(info: BigIntStats) {
  return info.birthtimeNs > 0n ? createHash("sha256").update([info.dev, info.ino, info.birthtimeNs].join("/")).digest("hex") : "";
}

const isNote = (name: string) => [".md", ".txt"].includes(extname(name));
const hidden = (name: string) => name.startsWith(".") || name.toLowerCase().endsWith(".noindex") ||
  ["artifacts", "node_modules"].includes(name.toLowerCase());
const protectedName = (path: string) => /^(agents|claude)\.md$/iu.test(path.split("/").at(-1) ?? "");
const protectedPath = (path: string) => protectedName(path) || /^\.(?:agents|claude)(?:\/|$)/iu.test(path);
// Something outside Dou staged changes in ~/AI (git add without a commit); Dou's own commit or undo would take them along.
const halfDone = "笔记里有别处改到一半、还没收尾的内容";
const unknownRevision = "无法在笔记历史里唯一核实这件事的原提交，未撤销";
const undoConflict = "这之后同一处又改过，没法直接撤销；跟 Dou 说要改回什么";
const missing = (error: unknown) => (error as NodeJS.ErrnoException).code === "ENOENT";

type TaskCommit = { id: number; status: string; changes: readonly string[]; prompt: string };

export function taskCommitSubject(task: TaskCommit) {
  const state = task.status === "已完成" ? "" : task.status === "已停止" ? " (stopped)" : " (unfinished)";
  return `Dou #${task.id}${state}: update ${task.changes.slice(0, 2).join(", ")}${task.changes.length > 2 ? " and more" : ""}`;
}

const paragraph = (text: string) => !text || text.endsWith("\n") ? text : text + "\n";
const commitMessage = (subject: string, body: string) => (subject ? paragraph(subject) + "\n" : "") + paragraph(body);

export function isWorkspaceNotePath(path: string): boolean {
  const names = path.split("/");
  return isNote(path) && !/[\\:\x00-\x1f\x7f]/u.test(path) && !names.some(name => !name || name === "." || name === ".." || hidden(name));
}

function parts(path: string) {
  if (!isWorkspaceNotePath(path)) throw new Error("use a workspace-relative Markdown or text path outside hidden and artifact directories");
  return path.split("/");
}

function nextRun(job: Job, now: number, done: readonly Done[] = []) {
  if (job.paused) return "paused";
  const time = undone(job, done, now);
  return time ? when(time, now) : "no further run";
}

// What a change to the schedule note did, in the words the conversation shows.
// Pairs an added and removed job that share the same label (or the same timing when edited in place) into one reschedule
// event instead of emitting separate add + delete lines.
function scheduleEvents(before: readonly Job[], after: readonly Job[]) {
  const label = (job: Job) => job.name ?? job.text;
  const describe = (job: Job) => `${job.when} · ${job.name ? jobTitle(job) : job.text}`;
  const old = new Map(before.map(job => [job.key, job]));
  const now = new Map(after.map(job => [job.key, job]));
  const added = after.filter(job => !old.has(job.key));
  const removed = before.filter(job => !now.has(job.key));
  const matchedOld = new Set<string>();
  const matchedNew = new Set<string>();
  const edited: string[] = [];

  for (const job of added) {
    const prev = removed.find(item => !matchedOld.has(item.key) && item.action === job.action && label(item) === label(job));
    if (!prev) continue;
    matchedOld.add(prev.key);
    matchedNew.add(job.key);
    edited.push(`已改定时任务 · ${prev.when} → ${job.when} · ${label(job)}`);
  }
  for (const job of added) {
    if (matchedNew.has(job.key)) continue;
    const prev = removed.find(item => !matchedOld.has(item.key) && item.action === job.action && item.when === job.when);
    if (!prev) continue;
    matchedOld.add(prev.key);
    matchedNew.add(job.key);
    edited.push(`已改定时任务 · ${job.when} · ${label(job)}`);
  }

  // A 看 job is the same job at another interval or with another end.
  for (const job of after) {
    const prev = old.get(job.key);
    if (prev && prev.when !== job.when) edited.push(`已改定时任务 · ${prev.when} → ${job.when} · ${label(job)}`);
  }

  return [
    ...edited,
    ...added.filter(job => !matchedNew.has(job.key)).map(job => "已加定时任务 · " + describe(job)),
    ...after.filter(job => old.has(job.key) && old.get(job.key)!.paused !== job.paused)
      .map(job => (job.paused ? "已暂停定时任务 · " : "已恢复定时任务 · ") + describe(job)),
    ...removed.filter(job => !matchedOld.has(job.key)).map(job => "已删定时任务 · " + describe(job)),
  ];
}

export type ReconcileResult = {
  changes: string[];
  events: string[];
  revertedProtected: string[];
  invalidSchedule: string[];
};

export class Workspace {
  onScheduleObserved?: (jobs: readonly Job[]) => void;
  readonly #root: string;
  readonly #identity: BigIntStats;
  #repository?: string;
  #prefix = "";
  #ceiling?: string;
  #author?: { name: string; email: string };
  #context = "";
  #carried: string[] = [];
  #last: Promise<unknown> = Promise.resolve();

  private constructor(root: string, identity: BigIntStats) {
    this.#root = root;
    this.#identity = identity;
  }

  get root(): string {
    return this.#root;
  }

  // Git reports names from the worktree root. Dou's receipts and the apps
  // always use names from the notes folder the owner selected.
  #notePath(path: string) { return path.startsWith(this.#prefix) ? path.slice(this.#prefix.length) : undefined; }

  get #authorKey() {
    return "dou.notes-" + createHash("sha256").update(this.#prefix).digest("hex") + ".author";
  }

  static async open(directory: string) {
    const root = await realpath(directory);
    const identity = await stat(root, { bigint: true });
    if (!identity.isDirectory()) throw new Error("工作区必须是目录");
    const workspace = new Workspace(root, identity);
    const top = await workspace.#gitRaw("rev-parse", "--show-toplevel").catch(() => "");
    if (top) {
      const prefix = await workspace.#gitRaw("rev-parse", "--show-prefix");
      workspace.#prefix = prefix.replace(/\n$/u, "");
      workspace.#repository = top.replace(/\n$/u, "");
      if (await realpath(join(workspace.#repository, workspace.#prefix)).catch(() => "") !== root) {
        throw new Error("Git 使用了另一处工作目录，请选择其中实际存放笔记的文件夹。");
      }
      if (workspace.#prefix) {
        const author = await workspace.#git("config", "--local", "--get", workspace.#authorKey).catch(() => "");
        if (author) {
          try {
            const { name, email } = JSON.parse(author);
            if (typeof name !== "string" || !name.trim() || typeof email !== "string" || !email.trim()) throw new Error();
            workspace.#author = { name, email };
          } catch { throw new Error("无法读取所选笔记的版本署名。"); }
        }
      }
    }
    // A new Git repository above an already-open notebook doesn't change who owns its history.
    workspace.#ceiling = dirname(workspace.#repository ?? root);
    await workspace.context();
    return workspace;
  }

  // The first Mac setup adopts only the chosen folder. Publish the initial Git
  // history after the baseline commit succeeds, so a failed setup can be retried.
  async prepareHistory(name = "", email = "") {
    await this.#rooted();
    const ensureIdentity = async (args: string[]) => {
      const configured = async (key: string) => this.#git(...args, "config", "--get", key).catch(() => "");
      const [oldName, oldEmail] = await Promise.all([configured("user.name"), configured("user.email")]);
      if (oldName && oldEmail) return;
      if (!name.trim() || /[<>\r\n]/u.test(name) || !/^[^\s<>@]+@[^\s<>@]+$/u.test(email.trim())) {
        throw Object.assign(new Error("这份笔记还没有版本署名。请填写你的姓名和邮箱。"), { code: "DOU_GIT_IDENTITY" });
      }
      if (this.#prefix) {
        const author = { name: name.trim(), email: email.trim() };
        await this.#git("config", "--local", this.#authorKey, JSON.stringify(author));
        this.#author = author;
      } else {
        await this.#git(...args, "config", "--local", "user.name", name.trim());
        await this.#git(...args, "config", "--local", "user.email", email.trim());
      }
    };
    if (this.#repository) return ensureIdentity([]);
    if (await lstat(join(this.#root, ".git")).then(() => true, e => { if (missing(e)) return false; throw e; })) {
      throw new Error("无法读取这个文件夹已有的 Git 历史，请检查它是否可以打开。");
    }

    const temp = await mkdtemp(join(this.#root, ".dou-history-"));
    try {
      await this.#git("init", "--quiet", temp);
      const gitDir = join(temp, ".git");
      const args = ["--git-dir", gitDir, "--work-tree", this.#root];
      await ensureIdentity(args);
      const candidates = (await this.#gitRaw(...args, "ls-files", "--others", "--exclude-standard", "-z")).split("\0");
      const paths = [];
      for (const path of candidates.filter(isWorkspaceNotePath)) {
        if ((await lstat(join(this.#root, path))).isFile()) paths.push(path);
      }
      if (paths.length) {
        const list = join(temp, "notes");
        await writeFile(list, paths.join("\0") + "\0", { mode: 0o600 });
        await this.#git(...args, "add", "--pathspec-from-file=" + list, "--pathspec-file-nul");
      }
      await this.#git(...args, "commit", "--allow-empty", "--quiet", "-m", "Keep the original notes before using Dou");
      await this.#rooted();
      await rename(gitDir, join(this.#root, ".git"));
      this.#repository = this.#root;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "DOU_GIT_IDENTITY") throw error;
      throw new Error("没能为这个文件夹保存笔记原版。请确认它可读写，再重试。", { cause: error });
    } finally {
      await rm(temp, { recursive: true, force: true });
    }
  }

  async *#walkNotes(dir = ""): AsyncGenerator<string> {
    const entries = await readdir(join(this.#root, dir), { withFileTypes: true }).catch(() => []);
    for (const entry of entries.sort((a, b) => (a.name < b.name ? -1 : 1))) {
      if (hidden(entry.name)) continue;
      const rel = dir ? `${dir}/${entry.name}` : entry.name;
      if (entry.isDirectory()) yield* this.#walkNotes(rel);
      else if (entry.isFile() && isNote(entry.name)) yield rel;
    }
  }

  // The notes every task was given, as `context` last read them.
  get carried(): readonly string[] {
    return this.#carried;
  }

  // Each note on how to do something, with what it is for: Dou carries this list, and reads a note when a message is that thing.
  async howtos(): Promise<string[]> {
    const lines: string[] = [];
    for await (const path of this.#walkNotes(howtoFolder)) {
      if (path === `${howtoFolder}/${indexNote}`) continue;
      const text = await this.#read(path, 128 << 10).then(note => note.text, () => "");
      const head = text.startsWith("---\n") ? text.slice(4, Math.max(4, text.indexOf("\n---", 4))) : "";
      lines.push(`- ${path}: ${/^description:\s*(.+)$/mu.exec(head)?.[1]?.replace(/^(["'])(.*)\1$/u, "$2") ?? ""}`);
    }
    return lines;
  }

  // These files change under a running service (an editor's save, a git pull); a read that lands mid-change keeps the last good copy.
  // Works seamlessly even on a brand-new empty folder or an unstructured Obsidian vault with neither note.
  async context(): Promise<string> {
    try {
      const readOptional = (path: string) => this.#read(path, 128 << 10).catch(error => {
        if (missing(error)) return undefined;
        throw error;
      });
      const about = await readOptional(aboutNote) ?? await readOptional("AGENTS.md");
      const index = await readOptional(indexNote);
      const carried = [about, index].filter(note => note !== undefined);
      const sections: string[] = [];
      if (this.#prefix) sections.push("The selected notes folder is part of a larger Git repository. Dou records changes locally. The owner handles pulls and pushes for the repository.");
      sections.push(...carried.map(note => `--- Workspace ${note.path} ---\n${note.text}`));
      const howtos = await this.howtos();
      if (howtos.length) sections.push(`--- ${howtoFolder}/ ---\n${howtos.join("\n")}`);
      if (!about || !index) {
        const files: string[] = [];
        for await (const rel of this.#walkNotes()) {
          files.push(rel);
          if (files.length >= 60) break;
        }
        sections.push(
          `--- Workspace onboarding (no ${about ? indexNote : aboutNote} yet) ---\n` +
          (files.length
            ? `Existing notes (${files.length >= 60 ? "first 60" : files.length}):\n${files.map(f => `- ${f}`).join("\n")}\nYou can read/search them directly and offer to draft an INDEX.md when helpful.`
            : `This personal memory folder is currently empty. When the user shares preferences, decisions, or asks you to remember something, create clean Markdown notes (e.g. ${aboutNote}, ${indexNote}) so their knowledge base grows naturally.`),
        );
      }
      this.#context = sections.join("\n\n");
      this.#carried = carried.map(note => note.path);
    } catch (error) {
      if (!this.#context) throw error;
    }
    return this.#context;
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
      return { path: resolved, fileId: fileIdentity(opened), links: opened.nlink, text: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buffer.subarray(0, size)) };
    } finally {
      await file.close();
    }
  }

  // Creates a note, or with `replace` rewrites an existing one, through a sibling temporary file.
  async #store(path: string, content: string, replace: boolean) {
    const names = parts(path);
    if (protectedName(path)) {
      throw new Error("AGENTS.md and CLAUDE.md are instructions for other agents and cannot be changed here; tell the user what you would change");
    }
    const schedule = names.length === 1 && names[0] === scheduleNote ? parseSchedule(content) : undefined;
    if (schedule?.errors.length) {
      throw new Error(`${scheduleNote} would have lines the program cannot read; keep each job in the note's format: ${schedule.errors.join("; ")}`);
    }
    const before = schedule && replace ? (await this.#readSchedule()).jobs : [];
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
    const dir = await mkdtemp(join(directory, ".dou-"));
    try {
      const temporary = join(dir, "note");
      await writeFile(temporary, content, { flag: "wx", mode: info ? info.mode & 0o777 : 0o644 });
      if (info) await chmod(temporary, info.mode & 0o777);
      await rename(temporary, join(directory, name));
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
    if (schedule) this.onScheduleObserved?.(schedule.jobs);
    const result = { path: relative(this.#root, await realpath(join(directory, name))), created: !info };
    if (!schedule) return result;
    const now = Date.now();
    return { ...result, events: scheduleEvents(before, schedule.jobs),
      jobs: schedule.jobs.map(job => `${job.when} · ${job.action}${jobLabel(job) && `「${jobLabel(job)}」`}：${job.text} → ${nextRun(job, now)}`) };
  }

  // Verifies a verbatim quotation on disk and rechecks this answer's earlier excerpts from the same note against it.
  // The source is the file's identity on disk, so a card opened later can follow a rename.
  async cite(rawPath: string, rawQuote: string, citations: Citation[]): Promise<Citation> {
    const quote = rawQuote.trim();
    if (!rawPath.trim()) throw new Error("give a workspace-relative note path");
    if (!quote || quote.length > 500 || quote.includes("\n")) throw new Error("quote one line of at most 500 characters");
    const note = await this.#read(rawPath.trim(), noteLimit);
    const lines = note.text.split("\n");
    const matchingLines = (words: string) => lines.flatMap((line, index) => line.includes(words) ? [index + 1] : []);
    const matches = matchingLines(quote);
    if (!matches.length) throw new Error("the quote does not appear in this note; copy it exactly");
    if (matches.length > 1) throw new Error(`the quote appears on ${matches.length} lines; quote more of the line`);
    const source = note.fileId;
    const citation = { path: note.path, line: matches[0]!, quote, source };
    const current = citations.flatMap(prior => {
      if (prior.path !== note.path) return [prior];
      if (prior.quote === quote) return [citation];
      const found = matchingLines(prior.quote);
      return found.length === 1 ? [{ ...prior, source, line: found[0]! }] : [];
    });
    if (!current.includes(citation)) current.push(citation);
    if (current.length > 8) throw new Error("this answer already has 8 citations");
    citations.splice(0, citations.length, ...current);
    return { path: citation.path, line: citation.line, quote };
  }

  // A change to one scheduled job that an app asks for, or the end of one with no time left, made by the program on that
  // job's line and committed on its own.
  async changeJob(key: string, change: "pause" | "resume" | "delete" | "end") {
    const done = await this.#serial(async () => {
      await this.#assertWriteReady(scheduleNote);
      const text = (await this.#read(scheduleNote, noteLimit)).text;
      const job = parseSchedule(text).jobs.find(job => job.key === key);
      if (!job) throw new Error("这个定时任务已经不在了");
      const lines = text.split("\n");
      const line = lines[job.line - 1]!;
      if (change === "delete" || change === "end") lines.splice(job.line - 1, 1);
      else lines[job.line - 1] = change === "pause"
        ? line.replace(/^([-*]\s+)(?:（停）|\(停\))?\s*/u, "$1（停）")
        : line.replace(/^([-*]\s+)(?:（停）|\(停\))\s*/u, "$1");
      return { line, stored: await this.#store(scheduleNote, lines.join("\n"), true) };
    });
    const subject = change === "end" ? "Dou: end a finished job" : `Dou app: ${change} a scheduled job`;
    const committed = await this.commit([scheduleNote], subject, done.line.trim());
    return { events: (done.stored as { events: string[] }).events, commit: committed };
  }

  // A whole note, for an app that shows a cited line in place. A citation's source is the cited file's identity on disk,
  // which a rename keeps. An atomic save replaces it, so otherwise the note at the cited path is shown and the app rechecks the quote.
  async note(path: string, source?: string) {
    parts(path);
    const note = await this.#read(path, noteLimit).catch(error => { if (source === undefined) throw error; });
    // Older sources append a Git anchor to the identity.
    const fileId = /^[a-f\d]{64}(?=:|$)/u.exec(source ?? "")?.[0];
    if (fileId && note?.fileId !== fileId) {
      for await (const candidate of this.#walkNotes()) {
        if (candidate === path) continue;
        const info = await lstat(join(this.#root, candidate), { bigint: true }).catch(() => undefined);
        if (!info?.isFile() || fileIdentity(info) !== fileId) continue;
        const found = await this.#read(candidate, noteLimit).catch(() => undefined);
        if (found?.fileId === fileId && found.links === 1n) return { path: found.path, text: found.text };
      }
    }
    return note ? { path: note.path, text: note.text } : { path, text: "", unavailable: "找不到当时引用的笔记，它可能已改名或删除。" };
  }

  // The notes that hold every word, for an app's search: those named for them first, then those that say them most, each at the
  // first line that does. The index and the agents' instructions mention everything and are about nothing.
  async search(query: string, limit = 8) {
    const words = [...new Set(query.toLowerCase().split(/\s+/u).filter(Boolean))];
    if (!words.length) return [];
    const found: { path: string; line?: number; named: boolean; count: number }[] = [];
    for await (const path of this.#walkNotes()) {
      if (path === indexNote || protectedPath(path)) continue;
      const text = (await this.#read(path, noteLimit).catch(() => undefined))?.text.toLowerCase();
      if (text === undefined) continue;
      const name = path.toLowerCase();
      const named = words.every(word => name.includes(word));
      if (!named && !words.every(word => text.includes(word))) continue;
      const line = text.split("\n").findIndex(line => words.some(word => line.includes(word))) + 1;
      found.push({ path, ...line ? { line } : {}, named, count: words.reduce((sum, word) => sum + text.split(word).length - 1, 0) });
    }
    return found.sort((a, b) => Number(b.named) - Number(a.named) || b.count - a.count).slice(0, limit)
      .map(({ path, line }) => ({ path, line }));
  }

  // The scheduled jobs, and the lines of the note that are not jobs the program can read. No note means no jobs.
  schedule() {
    return this.#serial(() => this.#readSchedule());
  }

  async #readSchedule() {
    const note = await this.#read(scheduleNote, noteLimit).catch(error => {
      if (!missing(error)) throw error;
    });
    const schedule = parseSchedule(note?.text ?? "");
    this.onScheduleObserved?.(schedule.jobs);
    return schedule;
  }

  // Validated schedule summary with next run times and what Max ticked off, served to every harness via `dou-tool schedule`.
  async scheduleSummary(records: Record<string, { done?: Done[] }>) {
    const parsed = await this.schedule();
    const now = Date.now();
    return {
      valid: parsed.errors.length === 0,
      errors: parsed.errors,
      jobs: parsed.jobs.map(job => {
        const done = records[job.key]?.done ?? [];
        return {
          when: job.when,
          action: job.action,
          ...(jobLabel(job) ? { name: jobLabel(job) } : {}),
          text: job.text,
          paused: job.paused,
          next: job.once && done.length ? "done" : nextRun(job, now, done),
          ...(done.length ? { ticked: done.map(({ due }) => when(due, now)).join("、") } : {}),
        };
      }),
    };
  }

  // The notes these commits wrote to, in the order given, each with the first line written that still stands in it: what an app
  // shows of what Dou last wrote down.
  async written(changes: readonly { path: string; revision: string; at: number }[], limit: number) {
    if (!await this.#isGitRepo()) return [];
    const found = new Map<string, { path: string; line: number; title: string; text: string; at: number }>();
    for (const { path, revision, at } of changes) {
      if (found.size >= limit) break;
      if (found.has(path)) continue;
      const note = await this.#read(path, noteLimit).catch(() => undefined);
      if (!note) continue;
      const lines = note.text.split("\n").map(line => line.trim());
      const diff = await this.#gitRaw("show", "--format=", "--unified=0", revision, "--", path).catch(() => "");
      // Front matter, headings, rules, tables and code say little on their own.
      const line = diff.split("\n").filter(line => /^\+(?!\+\+)/u.test(line)).map(line => line.slice(1).trim())
        .filter(text => /^(?:(?:[-*+]|\d+[.、]|>)\s)?[^-#|>\s`]/u.test(text) && !/^\w+:\s/u.test(text))
        .map(text => lines.indexOf(text)).find(index => index >= 0);
      if (line === undefined) continue;
      const undated = (text: string) => text.replace(/^\d{4}-\d{2}-\d{2}(?:\s|-|：|:|，)*/u, "") || text;
      const title = lines.find(line => /^#\s/u.test(line))?.slice(2) ?? path.slice(path.lastIndexOf("/") + 1).replace(/\.\w+$/u, "");
      found.set(path, { path, line: line + 1, title: undated(title.trim()), text: undated(lines[line]!.replace(/^(?:[-*+]|\d+[.、]|>)\s+(?:\[.\]\s*)?/u, "")), at });
    }
    return [...found.values()];
  }

  #git(...args: string[]) {
    return this.#gitRaw(...args).then(text => text.trim());
  }

  // Literal pathspecs: a note named `*.md` must not match every note.
  #gitRaw(...args: string[]) {
    // check-ignore takes literal filenames itself and rejects Git's global literal-pathspec magic.
    const flags = args[0] === "check-ignore" ? [] : ["--literal-pathspecs"];
    if (this.#author) flags.push("-c", "user.name=" + this.#author.name, "-c", "user.email=" + this.#author.email);
    if (this.#prefix) flags.push("--git-dir=" + join(this.#repository!, ".git"), "--work-tree=" + this.#repository);
    return new Promise<string>((resolve, reject) => {
      execFile("git", [...flags, "-C", this.#root, ...args], {
        timeout: 60_000, maxBuffer: noteLimit + (128 << 10),
        env: this.#ceiling ? { ...process.env, GIT_CEILING_DIRECTORIES: this.#ceiling } : process.env,
      }, (error, stdout, stderr) => error
        ? reject(Object.assign(new Error(stderr.trim().split("\n").at(-1) || error.message), { code: error.code }))
        : resolve(stdout));
    });
  }

  /** The folder a worker is given: the workspace, or `cwd` from there, by its real path. */
  folder(cwd = "."): Promise<string> {
    return realpath(resolve(this.#root, cwd));
  }

  // The note a worker names by its own path, absolute or from its folder; nothing when that is no note here. It may not exist
  // yet, and may be named through a link.
  noteAt(path: string, cwd: string): string | undefined {
    const file = resolve(cwd, path);
    let folder = dirname(file);
    while (!existsSync(folder)) folder = dirname(folder);
    const note = relative(this.#root, join(realpathSync(folder), relative(folder, file)));
    return isWorkspaceNotePath(note) ? note : undefined;
  }

  // Before a harness writes a note, refuse what the commit at the end of the task could not take.
  beforeNoteWrite(path: string, content: string) {
    return this.#serial(async () => {
      parts(path);
      if (path === scheduleNote) {
        const { errors } = parseSchedule(content);
        if (errors.length) throw new Error(`定时任务没有写入：${errors.join("；")}`);
      }
      await this.#assertWriteReady(path);
    });
  }

  async #isGitRepo() {
    const available = await this.#git("rev-parse", "--is-inside-work-tree").then(v => v === "true", () => false);
    if (!available && this.#repository) throw new Error("无法打开这份笔记原有的 Git 历史，请检查笔记文件夹。");
    return available;
  }

  async #statusEntries(): Promise<{ code: string; path: string }[]> {
    if (!await this.#isGitRepo()) return [];
    const raw = await this.#gitRaw("status", "--porcelain", "-z", "--untracked-files=all", "--", ".");
    const tokens = raw.split("\0").filter(Boolean);
    const out: { code: string; path: string }[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const entry = tokens[i]!;
      const code = entry.slice(0, 2);
      const path = this.#notePath(entry.slice(3));
      if (path) out.push({ code, path });
      if (code.includes("R") || code.includes("C")) i++;
    }
    return out;
  }

  // Snapshot of files already dirty before a task starts, so Dou never sweeps another session's uncommitted files into a task commit.
  dirtyFiles(): Promise<Set<string>> {
    return this.#serial(async () => new Set((await this.#statusEntries()).map(e => e.path)));
  }

  // What is changed and in no commit: files git tracks, and notes it has never seen. With no task running these are nobody's
  // work in progress, so no commit will take them.
  stranded(): Promise<string[]> {
    return this.#serial(async () => (await this.#statusEntries())
      .filter(({ code, path }) => code !== "??" || isWorkspaceNotePath(path)).map(({ path }) => path));
  }

  // The stranded files a task takes into its own commit because the user said to keep them: the ones named, or all of them.
  // Left where they are: another running task's unfinished edits, and what the reconciliation after the task would put back
  // (rules for other agents, a schedule that does not parse), which here would destroy an edit that is not Dou's.
  async keep(named: readonly string[], unfinished: readonly string[]) {
    const stranded = await this.stranded();
    const unknown = named.filter(path => !stranded.includes(path));
    if (unknown.length) throw new Error(`no uncommitted change in ${unknown.join(", ")}`);
    const unreadable = stranded.includes(scheduleNote) && (await this.schedule()).errors.length > 0;
    const asked = [...new Set(named.length ? named : stranded)];
    const kept = asked.filter(path => !unfinished.includes(path) && !protectedName(path) && !path.split("/").some(hidden) &&
      !(path === scheduleNote && unreadable));
    return { kept, left: asked.filter(path => !kept.includes(path)) };
  }

  async #restore(path: string, untracked: boolean) {
    if (untracked) await rm(join(this.#root, path), { force: true });
    else await this.#git("checkout", "--", path);
  }

  // SDK-agnostic post-turn reconciliation: finds all workspace notes changed by ANY harness (`dou-sdk`, `claude-sdk`, `codex-sdk`),
  // reverts any unauthorized edit to protected files (AGENTS.md/CLAUDE.md) or invalid 定时任务.md, and computes schedule events.
  // A file already changed when the task began belongs to someone else, unless the task wrote it itself (`written`): left out, a
  // note that two tasks edited at once stayed uncommitted, and so did every later edit to it (2026-11-23 to 11-26). A harness
  // that reports its writes also says which files its commands touched (`observed`), so an editor's save meanwhile stays out.
  reconcile(baselineDirty: ReadonlySet<string>, beforeSchedule: readonly Job[], written: readonly string[] = [],
    observed?: ReadonlySet<string>): Promise<ReconcileResult> {
    return this.#serial(async () => {
      const entries = (await this.#statusEntries()).filter(({ path }) =>
        written.includes(path) || (!baselineDirty.has(path) && (!observed || observed.has(path))));
      const changes: string[] = [];
      const events: string[] = [];
      const revertedProtected: string[] = [];
      const invalidSchedule: string[] = [];

      for (const entry of entries) {
        const untracked = entry.code === "??";
        if (protectedPath(entry.path)) {
          await this.#restore(entry.path, untracked).catch(() => {});
          revertedProtected.push(entry.path);
          continue;
        }
        if (entry.path === scheduleNote) {
          const parsed = await this.#readSchedule();
          if (parsed.errors.length) {
            await this.#restore(entry.path, untracked).catch(() => {});
            invalidSchedule.push(...parsed.errors);
            continue;
          }
          events.push(...scheduleEvents(beforeSchedule, parsed.jobs));
        }
        // Notes, and files git already tracks outside hidden folders: a script changed with a command lands with its task too.
        if (isWorkspaceNotePath(entry.path) || !untracked && !entry.path.split("/").some(hidden)) changes.push(entry.path);
      }
      return { changes, events, revertedProtected, invalidSchedule };
    });
  }

  // The commit just made, with what it changed and whether sync published it. A rebase during sync keeps it at the tip.
  async #committed() {
    const shared = await this.#shared();
    const unpushed = await this.#push();
    const rows = (await this.#git("show", "--numstat", "--format=", "HEAD")).split("\n").map(row => row.split("\t"));
    const sum = (column: number) => rows.reduce((total, row) => total + (Number(row[column]) || 0), 0);
    return { hash: await this.#git("rev-parse", "--short", "HEAD"), revision: await this.#git("rev-parse", "HEAD"),
      added: sum(0), removed: sum(1), pushed: shared && !unpushed, unpushed };
  }

  async #gitBusy() {
    const dir = await this.#git("rev-parse", "--absolute-git-dir");
    const paths = ["REVERT_HEAD", "CHERRY_PICK_HEAD", "MERGE_HEAD", "sequencer", "rebase-merge", "rebase-apply"];
    return (await Promise.all(paths.map(p => lstat(join(dir, p)).then(() => true, e => { if (missing(e)) return false; throw e; })))).some(Boolean);
  }

  #undoPaths(names: string) {
    return names.split("\0").filter(Boolean).map(name => {
      const path = this.#notePath(name);
      if (!path) throw new Error("撤销会影响所选笔记文件夹以外的文件，已保留现状");
      return path;
    });
  }

  // Undoes a task's commit with a new commit, so the undo can itself be undone. A short ID is upgraded only when it names one
  // object, and the commit must carry the task's message and touch only its files. A file changed since is left to the owner.
  revert(hash: string, task: TaskCommit) {
    return this.#serial(async () => {
      const original = /^[a-f\d]{4,64}$/u.test(hash) ? await this.#git("rev-parse", "--disambiguate=" + hash) : "";
      if (!/^(?:[a-f\d]{40}|[a-f\d]{64})$/u.test(original) || await this.#git("cat-file", "-t", original) !== "commit") throw new Error(unknownRevision);
      const paths = this.#undoPaths(await this.#gitRaw("diff-tree", "--root", "--no-commit-id", "--no-relative", "--no-renames", "--name-only", "-r", "-z", original));
      if (await this.#gitRaw("show", "-s", "--format=format:%B", original) !== commitMessage(taskCommitSubject(task), task.prompt) ||
          !paths.length || !paths.every(path => task.changes.includes(path))) throw new Error(unknownRevision);
      if (await this.#gitBusy()) throw new Error(`${halfDone}，先处理完才能撤销`);
      const head = await this.#git("rev-parse", "HEAD");
      // Git's three-way result of taking the change back out of HEAD, computed without touching the index or the files.
      const tree = await this.#git("merge-tree", "--write-tree", "--no-messages", "--merge-base=" + original, head, original + "^").catch(() => "");
      if (!tree || tree === await this.#git("rev-parse", head + "^{tree}")) throw new Error(undoConflict);
      const changed = this.#undoPaths(await this.#gitRaw("diff", "--no-relative", "--no-renames", "--name-only", "-z", head, tree));
      if ((await this.#statusEntries()).some(({ path }) => changed.includes(path))) throw new Error(undoConflict);
      const title = `Revert "${await this.#git("show", "-s", "--format=%s", original)}"`;
      const undo = await this.#git("commit-tree", tree, "-p", head, "-m", title, "-m", `This reverts commit ${original}.`);
      // Only the undone files follow the new HEAD; whatever else the owner has staged stays staged.
      await this.#git("update-ref", "-m", title, "HEAD", undo, head);
      await this.#git("restore", "--source=HEAD", "--staged", "--worktree", "--", ...changed);
      return this.#committed();
    });
  }

  #shared() {
    if (this.#prefix) return Promise.resolve(false);
    return this.#git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}").then(() => true, () => false);
  }

  pull() {
    return this.#serial(async () => {
      if (await this.#shared()) return this.#git("pull", "--ff-only", "--quiet").then(() => "", errorMessage);
      return "";
    });
  }

  // Says in Max's words why the commit did not reach the remote; git's own reason goes to the log.
  async #push() {
    if (!await this.#shared()) return "";
    const push = () => this.#git("push", "--quiet").then(() => "", errorMessage);
    if (!await push()) return "";
    const unsynced = (error: string) => {
      console.error("Dou could not push ~/AI:", error);
      return "这次改动还没同步出去";
    };
    // A rebase abort below must never end an operation the owner started.
    if (await this.#gitBusy()) return "笔记历史里还有进行中的操作，这次改动暂未同步";
    try {
      await this.#git("pull", "--rebase", "--quiet");
    } catch (error) {
      return this.#git("rebase", "--abort").then(() => "别处也改了同一段，这次改动还没同步出去", () => unsynced(errorMessage(error)));
    }
    const failed = await push();
    return failed && unsynced(failed);
  }

  // Whether the owner has staged any of these paths, which Dou's commit would take along.
  #indexClean(paths: readonly string[]) {
    return this.#git("diff", "--cached", "--quiet", "--ita-visible-in-index", "--", ...paths).then(() => true, () => false);
  }

  // What the commit at the end of the task could not take: a note Git ignores, a staged change to it, or a merge in progress.
  async #assertWriteReady(path: string) {
    if (!await this.#isGitRepo()) return;
    if (await this.#gitBusy() || !await this.#indexClean([path])) throw new Error(`${halfDone}，请先处理暂存的改动，这篇笔记尚未写入`);
    const ignored = await this.#git("check-ignore", "--quiet", "--", path).then(() => true, (error: { code: number }) => {
      if (error.code === 1) return false;
      throw new Error("无法核对笔记的版本设置，尚未写入");
    });
    if (ignored) throw new Error("此文件被 Git 忽略，无法为它保留可撤销的版本，尚未写入");
  }

  // One commit of exactly these paths as they are on disk. Whatever else the owner has staged stays staged.
  commit(paths: readonly string[], subject: string, body: string) {
    return this.#serial(async () => {
      if (!paths.length || !await this.#isGitRepo()) return;
      if (!await this.#indexClean(paths)) throw new Error(halfDone);
      const changed = (await this.#statusEntries()).filter(({ path }) => paths.includes(path));
      if (!changed.length) return;
      const untracked = changed.filter(({ code }) => code === "??").map(({ path }) => path);
      try {
        // A commit of named paths takes only files Git knows; intent-to-add makes a new note one of them.
        if (untracked.length) await this.#git("add", "--intent-to-add", "--", ...untracked);
        await this.#git("commit", "--quiet", "--only", "--cleanup=verbatim", "--message", subject, "--message", body,
          "--", ...changed.map(({ path }) => path));
      } catch (error) {
        if (untracked.length) await this.#git("reset", "--quiet", "--", ...untracked).catch(() => {});
        console.error("Dou could not commit to ~/AI:", errorMessage(error));
        throw new Error("记录改动时出错了，笔记里的改动还在");
      }
      return this.#committed();
    });
  }
}
