import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { constants } from "node:fs";
import { chmod, link, lstat, mkdir, mkdtemp, open, readdir, realpath, rename, rm, stat, writeFile } from "node:fs/promises";
import type { BigIntStats } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, extname, isAbsolute, join, relative } from "node:path";
import { errorMessage } from "./harness.ts";
import { next, parseSchedule, scheduleNote, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";

export const roots = ["AGENTS.md", "INDEX.md"] as const;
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
// Something outside Dou staged changes in ~/AI (git add without a commit); Dou's own commit or undo would take them along.
const halfDone = "笔记里有别处改到一半、还没收尾的内容";
const unknownRevision = "无法在笔记历史里唯一核实这件事的原提交，未撤销";
const undoConflict = "这之后同一处又改过，没法直接撤销；跟 Dou 说要改回什么";
const missing = (error: unknown) => (error as NodeJS.ErrnoException).code === "ENOENT";

type TaskCommit = { id: number; status: string; changes: readonly string[]; prompt: string; originals?: string; originalPaths?: readonly string[]; noteWrites?: Record<string, string> };

function originalRef(key: string, path?: string) {
  if (!/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/iu.test(key)) throw new Error(unknownRevision);
  return `refs/dou/originals/${key}/${path === undefined ? "commit" : createHash("sha256").update(path).digest("hex")}`;
}

const pendingCommitRef = (revision: string) => "refs/dou/pending-commits/" + revision;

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
  const names = path.split("/");
  if (!isNote(path) || /[\\:\x00-\x1f\x7f]/u.test(path) || names.some(name => !name || name === "." || name === ".." || hidden(name))) {
    throw new Error("use a workspace-relative Markdown or text path outside hidden and artifact directories");
  }
  return names;
}

// What a change to the schedule note did, in the words the conversation shows.
function scheduleEvents(before: readonly Job[], after: readonly Job[]) {
  const describe = (job: Job) => `${job.when} · ${job.name ?? job.text}`;
  const old = new Map(before.map(job => [job.key, job]));
  const now = new Map(after.map(job => [job.key, job]));
  return [
    ...after.filter(job => !old.has(job.key)).map(job => "已加定时任务 · " + describe(job)),
    ...after.filter(job => old.has(job.key) && old.get(job.key)!.paused !== job.paused)
      .map(job => (job.paused ? "已暂停定时任务 · " : "已恢复定时任务 · ") + describe(job)),
    ...before.filter(job => !now.has(job.key)).map(job => "已删定时任务 · " + describe(job)),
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
  #last: Promise<unknown> = Promise.resolve();

  private constructor(root: string, identity: BigIntStats) {
    this.#root = root;
    this.#identity = identity;
  }

  get root(): string {
    return this.#root;
  }

  // Git's index records names from the worktree root. Dou's receipts and the apps
  // always use names from the notes folder the owner selected.
  #repoPath(path: string) {
    if (path.split("/").some(name => !name || name === "." || name === "..")) throw new Error("文件路径不在所选笔记文件夹内。");
    return this.#prefix + path;
  }
  #notePath(path: string) { return path.startsWith(this.#prefix) ? path.slice(this.#prefix.length) : undefined; }

  get #authorKey() {
    return "dou.notes-" + createHash("sha256").update(this.#prefix).digest("hex") + ".author";
  }

  static async open(directory: string, expected?: Pick<BigIntStats, "dev" | "ino" | "birthtimeNs">) {
    const root = await realpath(directory);
    const identity = await stat(root, { bigint: true });
    if (expected && (root !== directory || expected.dev !== identity.dev || expected.ino !== identity.ino || expected.birthtimeNs !== identity.birthtimeNs)) {
      throw new Error("笔记文件夹刚有变动，请重新打开 Dou。");
    }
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

  // The root files change under a running service (an editor's save, a git pull); a read that lands mid-change keeps the last good copy.
  // Works seamlessly even on a brand-new empty folder or an unstructured Obsidian vault without AGENTS.md / INDEX.md.
  async context(): Promise<string> {
    try {
      const readOptional = (path: string) => this.#read(path, 128 << 10).catch(error => {
        if (missing(error)) return undefined;
        throw error;
      });
      const [rules, index] = await Promise.all(roots.map(readOptional));
      const sections: string[] = [];
      if (this.#prefix) sections.push("The selected notes folder is part of a larger Git repository. Dou records changes locally. The owner handles pulls and pushes for the repository.");
      if (rules) sections.push("--- Workspace AGENTS.md ---\n" + rules.text);
      if (index) sections.push("--- Workspace INDEX.md ---\n" + index.text);
      if (!rules || !index) {
        const files: string[] = [];
        for await (const rel of this.#walkNotes()) {
          files.push(rel);
          if (files.length >= 60) break;
        }
        sections.push(
          "--- Workspace onboarding (no AGENTS.md / INDEX.md yet) ---\n" +
          (files.length
            ? `Existing notes (${files.length >= 60 ? "first 60" : files.length}):\n${files.map(f => `- ${f}`).join("\n")}\nYou can read/search them directly and offer to draft an INDEX.md when helpful.`
            : "This personal memory folder is currently empty. When the user shares preferences, decisions, or asks you to remember something, create clean Markdown notes (e.g. 关于我.md, INDEX.md) so their knowledge base grows naturally."),
        );
      }
      this.#context = sections.join("\n\n");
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
  async #store(path: string, content: string, replace: boolean, restore = false) {
    const names = parts(path);
    if (protectedName(path)) {
      throw new Error("AGENTS.md and CLAUDE.md are instructions for other agents and cannot be changed here; tell the user what you would change");
    }
    const schedule = !restore && names.length === 1 && names[0] === scheduleNote ? parseSchedule(content) : undefined;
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
      jobs: schedule.jobs.map(job => `${job.when} · ${job.action}${job.name ? `「${job.name}」` : ""}：${job.text} → ${job.paused ? "paused" : (time => time ? "next " + when(time, now) : "no further run")(next(job, now))}`) };
  }

  // Recheck this answer's excerpts from the same note against the version just read.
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
    const revision = await this.#git("rev-parse", "--verify", "HEAD").catch(() => "");
    const recorded = revision && await this.#gitRaw("show", revision + ":" + this.#repoPath(note.path)).catch(() => undefined);
    // A task may cite its own edit before its final commit exists. Bind that later receipt to these bytes.
    const anchor = recorded === note.text && revision ? revision : ":" + createHash("sha256").update(note.text).digest("hex");
    const source = note.fileId + ":" + anchor;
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

  // A change the app asks for on one scheduled job, made by the program on that job's line and committed on its own.
  async changeJob(key: string, change: "pause" | "resume" | "delete") {
    const done = await this.#serial(async () => {
      if (this.#prefix) await this.#assertWriteReady(scheduleNote);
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

  // A whole note, for an app that shows a cited line in place.
  async note(path: string, source?: string, quote = "", line = 0) {
    parts(path);
    const read = (p: string) => this.#read(p, noteLimit);
    if (source === undefined) {
      const note = await read(path);
      return { path: note.path, text: note.text };
    }
    const unresolved = (reason: string) => ({ path, text: "", unavailable: reason });
    const uncertain = "无法确认现在的哪个文件是当时引用的笔记。";
    const legacy = /^t(\d{1,14})$/.exec(source);
    const fingerprint = /^([a-f0-9]{64}|):([a-f0-9]{4,64}|)(?::([a-f0-9]{64}))?$/.exec(source);
    if ((!legacy && !fingerprint) || !quote || quote.length > 500 || !Number.isSafeInteger(line) || line < 1) return unresolved(uncertain);
    const original = await read(path).catch(() => undefined);
    const fileId = fingerprint?.[1];
    if (fileId && original?.fileId === fileId) return { path: original.path, text: original.text };
    if (fileId) {
      // A rename or in-place edit preserves the open file's identity, even before a Git commit.
      for await (const candidate of this.#walkNotes()) {
        if (!isWorkspaceNotePath(candidate) || candidate === path) continue;
        const info = await lstat(join(this.#root, candidate), { bigint: true }).catch(() => undefined);
        if (!info?.isFile() || fileIdentity(info) !== fileId) continue;
        const found = await read(candidate).catch(() => undefined);
        if (found?.fileId !== fileId) continue;
        if (found.links !== 1n) return unresolved("这篇笔记有多个文件路径，无法确定改名后的位置。");
        return { path: found.path, text: found.text };
      }
    }

    // Git supplies continuity across atomic saves and checkouts that replace the inode.
    // A legacy timestamp is only a starting point: require the original words at that line.
    try {
      const tip = await this.#git("rev-parse", "HEAD");
      const base = legacy ? await this.#git("rev-list", "--first-parent", "-1", "--before=" + new Date(Number(legacy[1])).toISOString(), tip)
        : fingerprint?.[2];
      if (!base) return unresolved(uncertain);
      const before = await this.#gitRaw("show", base + ":" + this.#repoPath(path));
      if (fingerprint?.[3] && createHash("sha256").update(before).digest("hex") !== fingerprint[3]) return unresolved(uncertain);
      if (!before.split("\n")[line - 1]?.includes(quote) || !await this.#ancestor(base, tip)) return unresolved(uncertain);
      const current = await this.#followNote(path, base, tip);
      if (!current) return unresolved("笔记的移动记录不能唯一确定现在的位置。");
      const note = await read(current);
      if ((current !== path && note.links !== 1n) || note.text !== await this.#gitRaw("show", tip + ":" + this.#repoPath(current))) return unresolved(uncertain);
      if (fileId && current === path && before === note.text) return unresolved(uncertain);
      return { path: note.path, text: note.text };
    } catch { return unresolved(uncertain); }
  }

  async #followNote(path: string, base: string, tip: string): Promise<string | undefined> {
    const revisions = await this.#git("log", "--first-parent", "--diff-merges=first-parent", "--reverse", "--format=%H", base + ".." + tip, "--", path);
    for (const commit of revisions.split("\n").filter(Boolean)) {
      const old = await this.#git("rev-parse", commit + "^1:" + this.#repoPath(path));
      const changes = (await this.#gitRaw("diff-tree", "--no-commit-id", "-r", "--no-relative", "--no-renames", "--raw", "--no-abbrev", "-z", commit + "^1", commit)).split("\0");
      const additions: string[] = [];
      let deleted = false;
      let modified = false;
      let addedNote = false;
      for (let i = 0; i + 1 < changes.length; i += 2) {
        const [, mode, , blob, status] = changes[i]!.split(" ");
        const repoPath = changes[i + 1]!;
        const name = this.#notePath(repoPath);
        if (name === path && status === "T") return;
        if (name === path && status === "D") deleted = true;
        if (name === path && status === "M" && blob !== old) modified = true;
        if (status === "A" && mode?.startsWith("100") && isWorkspaceNotePath(name ?? repoPath)) {
          addedNote = true;
          if (name && blob === old) additions.push(name);
        }
      }
      // An edited move with immediate name reuse also appears as M + A. Neither path proves identity.
      if (modified && addedNote) return;
      if (!deleted && !additions.length) continue;
      if (!deleted || additions.length !== 1) return;
      // Git can pair one of several identical copies arbitrarily. Require a unique blob on both sides.
      for (const tree of [commit + "^1", commit]) {
        const entries = (await this.#gitRaw("ls-tree", "--full-tree", "-rz", tree)).split("\0");
        if (entries.filter(row => row.startsWith("100") && row.slice(0, row.indexOf("\t")).endsWith(" " + old)).length !== 1) return;
      }
      return this.#followNote(additions[0]!, commit, tip);
    }
    return path;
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

  // Validated schedule summary with next run times, served to every harness via `dou-tool schedule`.
  async scheduleSummary() {
    const parsed = await this.schedule();
    const now = Date.now();
    return {
      valid: parsed.errors.length === 0,
      errors: parsed.errors,
      jobs: parsed.jobs.map(job => ({
        when: job.when,
        action: job.action,
        ...(job.name ? { name: job.name } : {}),
        text: job.text,
        paused: job.paused,
        next: job.paused ? "paused" : (time => time ? when(time, now) : "no further run")(next(job, now)),
      })),
    };
  }

  // Literal pathspecs: a note named `*.md` must not match every note.
  #git(...args: string[]) {
    return this.#gitRaw(...args).then(text => text.trim());
  }

  #gitRaw(...args: string[]) {
    return this.#runGit(args);
  }

  #filteredBlob(path: string, blob: string) {
    return this.#gitRaw("cat-file", "--filters", "--path=" + this.#repoPath(path), blob);
  }

  #gitArgs(args: string[]) {
    // check-ignore takes literal filenames itself and rejects Git's global literal-pathspec magic.
    const flags = args[0] === "check-ignore" ? [] : ["--literal-pathspecs"];
    if (this.#author) flags.push("-c", "user.name=" + this.#author.name, "-c", "user.email=" + this.#author.email);
    if (this.#prefix) flags.push("--git-dir=" + join(this.#repository!, ".git"), "--work-tree=" + this.#repository);
    return [...flags, "-C", this.#root, ...args];
  }

  #runGit(args: string[], input?: string | Buffer, index?: string) {
    return new Promise<string>((resolve, reject) => {
      const child = execFile("git", this.#gitArgs(args), {
        timeout: 60_000, maxBuffer: noteLimit + (128 << 10),
        env: { ...process.env, ...(this.#ceiling ? { GIT_CEILING_DIRECTORIES: this.#ceiling } : {}),
          ...(index ? { GIT_INDEX_FILE: index } : {}) },
      }, (error, stdout, stderr) => error
        ? reject(Object.assign(new Error(stderr.trim().split("\n").at(-1) || error.message), { code: error.code }))
        : resolve(stdout));
      if (input !== undefined) {
        child.stdin?.on("error", () => {}); // The child reports an early exit through its callback.
        child.stdin?.end(input);
      }
    });
  }

  // Called with the SDK's actual pre-write text. A private ref keeps that blob through GC
  // without making it a parent of the public task commit or altering the owner's index.
  beforeNoteWrite(key: string, path: string, original: { text: string; mode: number } | undefined,
    change: { content: string; edit?: { from: string; to: string } }, previous?: string, firstAfterKeep = false) {
    return this.#serial(async () => {
      parts(path);
      if (path === scheduleNote) {
        const { errors } = parseSchedule(change.content);
        if (errors.length) throw new Error(`定时任务没有写入：${errors.join("；")}`);
      }
      if (!await this.#isGitRepo()) return;
      await this.#assertWriteReady(path);
      const ignored = await this.#git("check-ignore", "--quiet", "--", path).then(() => true, (error: { code: number }) => {
        if (error.code === 1) return false;
        throw new Error("无法核对笔记的版本设置，尚未写入");
      });
      if (ignored) throw new Error("此文件被 Git 忽略，无法为它保留可撤销的版本，尚未写入");
      // Apply the next replacement to Dou's last saved version. Unrelated words
      // added in an editor between tool calls stay in the working copy.
      let projected = change.content;
      const prior = previous?.startsWith("0 ") ? undefined : previous;
      const mode = prior?.split(" ")[0] ?? (original && original.mode & 0o100 ? "100755" : "100644");
      if ((previous && !prior && original) || (mode !== "100644" && mode !== "100755")) throw new Error("这篇笔记已在别处更换，请核对后再改。");
      if (prior) {
        const owned = await this.#filteredBlob(path, prior.split(" ")[1]!);
        if (!change.edit || !original) throw new Error("这篇笔记已在别处重新创建，请核对后再改。");
        if (original.text !== owned) {
          const { from, to } = change.edit;
          if (!from || owned.split(from).length !== 2) throw new Error("编辑器也改了同一段，已保留现文。");
          projected = owned.replace(from, () => to);
          if (path === scheduleNote && parseSchedule(projected).errors.length) throw new Error("两处修改后的定时任务需要一起核对。");
        }
      }
      const blobOf = async (text: string) => {
        const blob = (await this.#runGit(["hash-object", "-w", "--path=" + path, "--stdin"], text)).trim();
        if (await this.#filteredBlob(path, blob) !== text) {
          throw new Error("Git 的格式转换无法还原这篇笔记的原文");
        }
        return blob;
      };
      const postimage = `${mode} ${await blobOf(projected)}`;
      if (previous && !firstAfterKeep) return { postimage };
      try {
        const entry = (await this.#gitRaw("ls-files", "--stage", "-z", "--", path)).split("\t")[0];
        // A first SDK edit after keep must undo to what was kept, even if the editor has since saved again.
        const before = firstAfterKeep ? prior : original ? `${mode} ${await blobOf(original.text)}` : undefined;
        if (entry === (before ? before + " 0" : "")) return { postimage, saved: false };
        const tree = (await this.#runGit(["mktree"], before ? before.replace(" ", " blob ") + "\tnote\n" : "")).trim();
        await this.#git("update-ref", originalRef(key, path), tree);
        return { postimage, saved: true };
      } catch {
        throw new Error("没能保存这篇笔记改动前的原文，尚未写入");
      }
    });
  }

  // An empty tree records an absent working file. A missing ref is an error.
  async #originalEntry(key: string, path: string) {
    const entry = await this.#git("ls-tree", "--full-tree", originalRef(key, path)).catch(() => undefined);
    if (entry === "") return;
    const file = /^(100644|100755) blob ([\da-f]{40}|[\da-f]{64})\tnote$/u.exec(entry ?? "");
    if (!file) throw new Error("找不到这次改动前保存在本机的原文");
    return `${file[1]} ${file[2]}`;
  }

  async #changedFromOriginal(key: string, path: string) {
    const before = await this.#originalEntry(key, path);
    const info = await lstat(join(this.#root, path)).catch(error => { if (!missing(error)) throw error; });
    if (!info) return before !== undefined;
    if (!info.isFile()) throw new Error("原笔记已被其他文件替换，无法核对这次改动");
    const blob = await this.#git("hash-object", "--", path);
    return before !== `${info.mode & 0o100 ? "100755" : "100644"} ${blob}`;
  }

  async #noteChanged(task: Pick<TaskCommit, "originals" | "originalPaths" | "noteWrites">, path: string) {
    const saved = task.originalPaths?.includes(path);
    const after = task.noteWrites && Object.hasOwn(task.noteWrites, path) ? task.noteWrites[path] : undefined;
    if (after === undefined) return saved && task.originals ? this.#changedFromOriginal(task.originals, path) : true;
    if (!after) return false;
    const before = saved && task.originals ? await this.#originalEntry(task.originals, path) :
      (await this.#gitRaw("ls-files", "--stage", "-z", "--", path)).split(" 0\t")[0];
    return after.startsWith("0 ") ? !!before : before !== after;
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
    const asked = [...new Set(named.length ? named : stranded)];
    const kept = asked.filter(path => !unfinished.includes(path) && !protectedName(path) && !path.split("/").some(hidden));
    const entries: Record<string, string> = Object.create(null);
    if (kept.length) await this.#serial(async () => {
      // Stage only the selected paths in a private index. Git handles binary files, modes and deletions.
      const temp = await mkdtemp(join(tmpdir(), "dou-keep-"));
      try {
        const index = join(temp, "index");
        const list = ["--stage", "-z", "--", ...kept];
        await this.#runGit(["update-index", "-z", "--index-info"], await this.#gitRaw("ls-files", "--full-name", ...list), index);
        await this.#runGit(["add", "--", ...kept], undefined, index);
        const deleted = "0 " + "0".repeat((await this.#git("hash-object", "/dev/null")).length);
        for (const path of kept) entries[path] = deleted;
        const staged = await this.#runGit(["ls-files", ...list], undefined, index);
        for (const row of staged.split("\0").filter(Boolean)) {
          const tab = row.indexOf("\t");
          const path = row.slice(tab + 1);
          if (!Object.hasOwn(entries, path)) throw new Error("所选的文件已经变为目录，请重新选择要保留的文件。");
          const [mode, blob] = row.slice(0, tab).split(" ");
          entries[path] = `${mode} ${blob}`;
        }
        const schedule = entries[scheduleNote];
        if (schedule && schedule !== deleted) {
          const text = await this.#filteredBlob(scheduleNote, schedule.split(" ")[1]!);
          if (parseSchedule(text).errors.length) delete entries[scheduleNote];
        }
      } finally {
        await rm(temp, { recursive: true, force: true });
      }
    });
    return { entries, kept: Object.keys(entries), left: asked.filter(path => !Object.hasOwn(entries, path)) };
  }

  async #restore(path: string, untracked: boolean, originals?: string) {
    if (originals) {
      const entry = await this.#originalEntry(originals, path);
      if (!entry) return rm(join(this.#root, path), { force: true });
      const text = await this.#filteredBlob(path, entry.split(" ")[1]!);
      await this.#store(path, text, true, true);
      return;
    }
    if (untracked) await rm(join(this.#root, path), { force: true });
    else await this.#git("checkout", "--", path);
  }

  // SDK-agnostic post-turn reconciliation: finds all workspace notes changed by ANY harness (`dou-sdk`, `claude-sdk`, `codex-sdk`),
  // reverts any unauthorized edit to protected files (AGENTS.md/CLAUDE.md) or invalid 定时任务.md, and computes schedule events.
  // A file already changed when the task began belongs to someone else, unless the task wrote it itself (`written`): left out, a
  // note that two tasks edited at once stayed uncommitted, and so did every later edit to it (2026-11-23 to 11-26).
  reconcile(baselineDirty: ReadonlySet<string>, beforeSchedule: readonly Job[], written: readonly string[] = [],
    task?: Pick<TaskCommit, "originals" | "originalPaths" | "noteWrites">, observed?: ReadonlySet<string>): Promise<ReconcileResult> {
    return this.#serial(async () => {
      const entries = (await this.#statusEntries()).filter(({ path }) =>
        written.includes(path) || (!baselineDirty.has(path) && (!observed || observed.has(path))));
      const changes: string[] = [];
      const events: string[] = [];
      const revertedProtected: string[] = [];
      const invalidSchedule: string[] = [];

      for (const entry of entries) {
        if (task?.noteWrites?.[entry.path] === "") continue;
        const untracked = entry.code === "??";
        if (protectedName(entry.path)) {
          await this.#restore(entry.path, untracked).catch(() => {});
          revertedProtected.push(entry.path);
          continue;
        }
        if (entry.path === scheduleNote) {
          const owned = task?.noteWrites?.[entry.path];
          const parsed = owned ? parseSchedule(owned.startsWith("0 ") ? "" :
            await this.#filteredBlob(entry.path, owned.split(" ")[1]!)) : await this.#readSchedule();
          if (parsed.errors.length) {
            await this.#restore(entry.path, untracked, task?.originalPaths?.includes(entry.path) ? task.originals : undefined);
            invalidSchedule.push(...parsed.errors);
            continue;
          }
          events.push(...scheduleEvents(beforeSchedule, parsed.jobs));
        }
        // Notes, and files git already tracks outside hidden folders: a script changed with a command lands with its task too.
        if (isWorkspaceNotePath(entry.path) || !untracked && !entry.path.split("/").some(hidden)) changes.push(entry.path);
      }

      // Correcting a local edit back to HEAD is still an actual, undoable change.
      for (const path of new Set([...(task?.originalPaths ?? []), ...Object.keys(task?.noteWrites ?? {})])) {
        if (!task || !written.includes(path) || protectedName(path) || (path === scheduleNote && invalidSchedule.length)) continue;
        const at = changes.indexOf(path);
        if (await this.#noteChanged(task, path)) {
          if (at === -1) changes.push(path);
        } else if (at !== -1) changes.splice(at, 1);
      }
      return { changes, events, revertedProtected, invalidSchedule };
    });
  }

  #ancestor(commit: string, tip: string) {
    return this.#git("merge-base", "--is-ancestor", commit, tip).then(() => true, () => false);
  }

  // Reconstruct Git's three-way result on that parent without touching the worktree or index.
  #mergedTree(base: string, parent: string, change: string) {
    return this.#git("merge-tree", "--write-tree", "--no-messages", "--merge-base=" + base, parent, change);
  }

  async #parent(commit: string) {
    return await this.#git("show", "-s", "--format=%P", commit) || await this.#git("hash-object", "-t", "tree", "/dev/null");
  }

  async #appliedToParent(base: string, change: string, candidate: string) {
    const parent = await this.#parent(candidate);
    const tree = await this.#mergedTree(base, parent, change).catch(() => "");
    return tree === await this.#git("rev-parse", candidate + "^{tree}") &&
      tree !== await this.#git("rev-parse", parent + "^{tree}");
  }

  async #candidates(text: string) {
    return (await this.#git("log", "--no-merges", "--fixed-strings", "--grep=" + text, "--format=%H", "HEAD")).split("\n").filter(Boolean);
  }

  // A rebase can change the object name. Require both its original author/message and
  // the exact tree Git produces by applying the original change onto the candidate's parent.
  async #inHistory(original: string) {
    if (await this.#ancestor(original, "HEAD")) return original;
    const format = "--format=format:%an%x00%ae%x00%aI%x00%B";
    const signature = await this.#gitRaw("show", "-s", format, original);
    const subject = await this.#git("show", "-s", "--format=%s", original);
    const parent = await this.#parent(original);
    const sameTree = async (a: string, b: string) => await this.#git("rev-parse", a + "^{tree}") === await this.#git("rev-parse", b + "^{tree}");
    const empty = await sameTree(original, parent);
    const matches = [];
    for (const candidate of await this.#candidates(subject)) {
      if (await this.#gitRaw("show", "-s", format, candidate) !== signature) continue;
      if (empty ? await sameTree(candidate, await this.#parent(candidate)) :
        await this.#appliedToParent(parent, original, candidate)) matches.push(candidate);
    }
    return matches.length === 1 ? matches[0] : undefined;
  }

  // Report this particular commit, even if a later commit is now HEAD.
  async #committed(written: string, sync = true) {
    const shared = await this.#shared();
    const failure = shared && sync ? await this.#push() : "";
    const revision = await this.#inHistory(written) ?? written;
    const rows = (await this.#git("show", "--numstat", "--format=", revision)).split("\n").map(row => row.split("\t"));
    const sum = (column: number) => rows.reduce((total, row) => total + (Number(row[column]) || 0), 0);
    const pushed = shared && await this.#ancestor(revision, "@{upstream}");
    return { hash: await this.#git("rev-parse", "--short", revision), revision, added: sum(0), removed: sum(1), pushed,
      unpushed: pushed || !shared ? "" : failure || "这次改动还未同步出去" };
  }

  async #gitBusy() {
    const dir = await this.#git("rev-parse", "--absolute-git-dir");
    const paths = ["REVERT_HEAD", "CHERRY_PICK_HEAD", "MERGE_HEAD", "sequencer", "rebase-merge", "rebase-apply"];
    return (await Promise.all(paths.map(p => lstat(join(dir, p)).then(() => true, e => { if (missing(e)) return false; throw e; })))).some(Boolean);
  }

  // Give Git exactly Dou's edit to reverse. The real task's parent may have never
  // contained this note, or may lack an owner's earlier work on another line.
  async #privateChange(task: TaskCommit, original: string, current: string | undefined) {
    const paths = task.originalPaths ?? [];
    if (!paths.length) {
      if (task.originals && await this.#git("show-ref", "--verify", "--quiet", originalRef(task.originals)).then(() => true, () => false)) throw new Error(unknownRevision);
      return;
    }
    if (!paths.every(path => task.changes.includes(path))) throw new Error(unknownRevision);
    if (!task.originals) throw new Error(unknownRevision);
    const source = await this.#git("rev-parse", "--verify", originalRef(task.originals) + "^{commit}").catch(() => "");
    if (!source || source !== original && (!current || await this.#inHistory(source) !== current)) throw new Error(unknownRevision);
    const entries = [];
    for (const path of paths) {
      const entry = await this.#originalEntry(task.originals, path) ?? `0 ${"0".repeat(source.length)}`;
      entries.push(`${entry}\t${this.#repoPath(path)}\0`);
    }
    const temp = await mkdtemp(join(tmpdir(), "dou-undo-"));
    try {
      const index = join(temp, "index");
      await this.#runGit(["read-tree", await this.#parent(source)], undefined, index);
      await this.#runGit(["update-index", "-z", "--index-info"], entries.join(""), index);
      const tree = (await this.#runGit(["write-tree"], undefined, index)).trim();
      // Reproduce the same object ID on every retry, even after a rebase, changing
      // the branch or installing on a Mac with a different Git identity or clock.
      const raw = await this.#gitRaw("cat-file", "commit", source);
      const [headers, ...body] = raw.split("\n\n");
      const identity = headers!.split("\n").filter(line => /^(author|committer) /u.test(line)).join("\n");
      const object = (content: string) => this.#runGit(["hash-object", "-w", "-t", "commit", "--stdin"], content).then(id => id.trim());
      const parent = await object(`tree ${tree}\n${identity}\n\nOriginal notes before ${source}\n`);
      const resultTree = await this.#git("rev-parse", source + "^{tree}");
      return await object(`tree ${resultTree}\nparent ${parent}\n${identity}\n\n${body.join("\n\n")}`);
    } finally {
      await rm(temp, { recursive: true, force: true });
    }
  }

  async #undoDiskEntry(path: string) {
    await this.#rooted();
    let file = this.#root;
    const names = path.split("/");
    for (const [i, name] of names.entries()) {
      file = join(file, name);
      const info = await lstat(file, { bigint: true }).catch(error => { if (!missing(error)) throw error; });
      if (!info) return "";
      if (i < names.length - 1) {
        if (!info.isDirectory()) throw new Error(undoConflict);
        continue;
      }
      if (!info.isFile() || info.size > BigInt(noteLimit)) throw new Error("无法安全读取这次撤销涉及的工作区文件，请核对笔记");
      const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
      try {
        if (!sameFile(info, await handle.stat({ bigint: true })) || await realpath(file) !== file) throw new Error(undoConflict);
        const bytes = await handle.readFile();
        const end = await handle.stat({ bigint: true });
        await this.#rooted();
        if (end.ctimeNs !== info.ctimeNs || !sameFile(end, await lstat(file, { bigint: true })) || await realpath(file) !== file) throw new Error(undoConflict);
        const blob = (await this.#runGit(["hash-object", "-w", "--path=" + path, "--stdin"], bytes)).trim();
        if (!bytes.equals(Buffer.from(await this.#filteredBlob(path, blob)))) {
          throw new Error("Git 无法原样保留这篇笔记的现有内容，未撤销");
        }
        return `${info.mode & 0o100n ? "100755" : "100644"} ${blob}`;
      } finally { await handle.close(); }
    }
    throw new Error(undoConflict);
  }

  #undoPaths(names: string) {
    return names.split("\0").filter(Boolean).map(name => {
      const path = this.#notePath(name);
      if (!path) throw new Error("撤销会影响所选笔记文件夹以外的文件，已保留现状");
      return path;
    });
  }

  // Git's inverse and the working file can differ in both content and permissions,
  // even when git status is clean. Preserve the owner's working file across retries.
  async #applyUndo(ref: string, pending: string, head: string, target: string, tree: string, title: string) {
    const paths = this.#undoPaths(await this.#gitRaw("diff", "--no-relative", "--no-renames", "--name-only", "-z", head, tree));
    const temp = await mkdtemp(join(tmpdir(), "dou-undo-"));
    const index = join(temp, "index");
    const indexed = (args: string[], input?: string) => this.#runGit(args, input, index);
    const entry = (revision: string, path: string) => this.#git("ls-tree", "--format=%(objectmode) %(objectname)", revision, "--", path);
    try {
      const headTree = await this.#git("rev-parse", head + "^{tree}");
      let undo = pending ? await this.#git("rev-parse", pending + "^1") : "";
      if (undo && (await this.#parent(undo) !== head || await this.#git("rev-parse", undo + "^{tree}") !== tree)) undo = "";
      const staged = this.#prefix ? "" : await this.#git("write-tree");
      const atHead = this.#prefix ? await this.#indexClean(paths, head) : staged === headTree;
      const atUndo = !!undo && (this.#prefix ? await this.#indexClean(paths, tree) : staged === tree);
      if (!atHead && !atUndo) throw new Error(halfDone);
      const publish = async () => {
        if (this.#prefix) await this.#publishTree(head, undo, title, paths, atUndo);
        else {
          if (await this.#git("rev-parse", "HEAD") !== head) throw new Error("笔记历史刚有新提交，请重新撤销");
          const actual = await this.#git("write-tree");
          if (actual !== headTree && actual !== tree) throw new Error(halfDone);
          if (actual !== tree) await this.#git("read-tree", "-i", "-m", head, undo);
          await this.#git("update-ref", "-m", title, "HEAD", undo, head);
        }
        await this.#git("update-ref", "-d", ref, pending);
      };
      // The real index is updated only after every working file has been written.
      // A later owner edit in this window already belongs on top of the undo.
      if (atUndo) return await publish();
      const observed = await Promise.all(paths.map(path => this.#undoDiskEntry(path)));
      const matchesPlan = undo && (await Promise.all(paths.map(async (path, i) =>
        observed[i] === await entry(pending + "^2", path) || observed[i] === await entry(pending, path)))).every(Boolean);
      if (!matchesPlan) {
        // An outside commit or a new save since an interrupted merge can still be
        // compatible. Build the new plan from today's HEAD and actual file bytes.
        await indexed(["read-tree", head]);
        await indexed(["update-index", "-z", "--index-info"], paths.map((path, i) =>
          `${observed[i] || "0 " + "0".repeat(head.length)}\t${this.#repoPath(path)}\0`).join(""));
        const local = await this.#git("commit-tree", (await indexed(["write-tree"])).trim(), "-p", head, "-m", "Notes before undo");
        undo ||= await this.#git("commit-tree", tree, "-p", head, "-m", title, "-m", `This reverts commit ${target}.`);
        const merged = await this.#mergedTree(head, local, undo).catch(() => "");
        if (!merged) throw new Error(undoConflict);
        // First parent is the public receipt. Second parent keeps the owner's input.
        const next = await this.#git("commit-tree", merged, "-p", undo, "-p", local, "-m", "Pending note undo");
        await this.#git("update-ref", ref, next, pending);
        pending = next;
      }
      // Materialize through the Git filters before publishing. Renaming out of a
      // private sibling directory also keeps a 0600 working note private.
      await indexed(["read-tree", pending]);
      for (const [i, path] of paths.entries()) {
        const before = observed[i]!;
        const after = await entry(pending, path);
        if (before === after) continue;
        if (after && !/^100(?:644|755) /.test(after)) throw new Error(undoConflict);
        const file = join(this.#root, path);
        let directory = this.#root;
        for (const name of path.split("/").slice(0, -1)) {
          directory = join(directory, name);
          await mkdir(directory).catch(error => { if (error.code !== "EEXIST") throw error; });
          if (!(await lstat(directory)).isDirectory()) throw new Error(undoConflict);
        }
        const staging = await mkdtemp(join(directory, ".dou-undo-"));
        try {
          const replacement = join(staging, this.#repoPath(path));
          if (after) await indexed(["checkout-index", "--prefix=" + staging + "/", "--", path]);
          const info = await lstat(file).catch(error => { if (!missing(error)) throw error; });
          if (before !== await this.#undoDiskEntry(path)) throw new Error(undoConflict);
          if (!after) await rm(file);
          else if (!info) await link(replacement, file);
          else {
            let mode = info.mode & 0o777;
            if (before.slice(0, 6) !== after.slice(0, 6)) mode = after.startsWith("100755") ? mode | ((mode & 0o444) >> 2) : mode & ~0o111;
            await chmod(replacement, mode);
            await rename(replacement, file);
          }
        } finally { await rm(staging, { recursive: true, force: true }); }
      }
      await publish();
    } finally { await rm(temp, { recursive: true, force: true }); }
  }

  // Upgrade a short ID only when it names exactly one object, then verify the actual task commit.
  revert(hash: string, task: TaskCommit, legacyEdits?: ReadonlyMap<string, (string | { oldText: string; newText: string })[]>) {
    return this.#serial(async () => {
      const original = /^[a-f\d]{4,64}$/u.test(hash) ? await this.#git("rev-parse", "--disambiguate=" + hash) : "";
      if (!/^(?:[a-f\d]{40}|[a-f\d]{64})$/u.test(original) || await this.#git("cat-file", "-t", original) !== "commit") throw new Error(unknownRevision);
      const body = await this.#gitRaw("show", "-s", "--format=format:%B", original);
      const paths = this.#undoPaths(await this.#gitRaw("diff-tree", "--root", "--no-commit-id", "--no-relative", "--no-renames", "--name-only", "-r", "-z", original));
      if (body !== commitMessage(taskCommitSubject(task), task.prompt) || !paths.every(path => task.changes.includes(path))) throw new Error(unknownRevision);
      const current = await this.#inHistory(original);
      const privateChange = await this.#privateChange(task, original, current);
      if (!paths.length && !privateChange) throw new Error(unknownRevision);
      // Git writes the ID of the actual (possibly rebased) commit into the receipt.
      // Match the entire inverse tree, so quoting the message isn't enough evidence.
      const title = `Revert "${await this.#git("show", "-s", "--format=%s", original)}"`;
      const receipt = async () => {
        const matches = [];
        for (const candidate of await this.#candidates(title)) {
          const text = await this.#gitRaw("show", "-s", "--format=format:%B", candidate);
          if (!text.startsWith(title + "\n\n")) continue;
          const source = /^This reverts commit ([a-f\d]{40}|[a-f\d]{64})\.\n$/u.exec(text.slice(title.length + 2))?.[1];
          if (!source) continue;
          if (privateChange ? source !== privateChange : source !== original && source !== current &&
              (!current || await this.#inHistory(source).catch(() => undefined) !== current)) continue;
          if (await this.#appliedToParent(source, await this.#parent(source), candidate)) matches.push(candidate);
        }
        if (matches.length > 1) throw new Error(unknownRevision);
        return matches[0];
      };
      const existing = await receipt();
      const planRef = `refs/dou/pending-undo/${original}`;
      const plan = await this.#git("rev-parse", "--verify", planRef).catch(() => "");
      if (existing) {
        if (plan && await this.#git("rev-parse", plan + "^1") === existing) await this.#git("update-ref", "-d", planRef, plan);
        return this.#committed(existing, false);
      }
      if (!current) throw new Error(unknownRevision);
      if (legacyEdits) {
        const unsafe = "无法核实这次提交里哪些改动应该撤销，已保留原文件。请核对后再改。";
        const change = privateChange ?? original;
        const parent = await this.#parent(change);
        // A rebase can change the public delta. Check every path in the actual inverse.
        const affected = privateChange ? this.#undoPaths(await this.#gitRaw("diff", "--no-relative", "--no-renames", "--name-only", "-z", parent, change)) : paths;
        for (const path of affected) {
          if (task.noteWrites && Object.hasOwn(task.noteWrites, path) && task.noteWrites[path]) continue;
          const ops = legacyEdits.get(path);
          if (!task.changes.includes(path) || !ops?.length) throw new Error(unsafe);
          const entry = await this.#git("ls-tree", "--format=%(objectmode) %(objectname)", parent, "--", path);
          const [mode, blob] = entry.split(" ");
          if (entry && mode !== "100644" && mode !== "100755") throw new Error(unsafe);
          let text = blob ? await this.#filteredBlob(path, blob) : undefined;
          for (const op of ops) {
            if (typeof op === "string") {
              if (text !== undefined) throw new Error(unsafe);
              text = op;
            } else {
              if (text === undefined || !op.oldText || text.split(op.oldText).length !== 2) throw new Error(unsafe);
              text = text.replace(op.oldText, () => op.newText);
            }
          }
          const expected = (await this.#runGit(["hash-object", "--path=" + path, "--stdin"], text)).trim();
          const saved = await this.#git("ls-tree", "--format=%(objectmode) %(objectname)", change, "--", path);
          if (saved !== `${mode || "100644"} ${expected}`) throw new Error(unsafe);
        }
      }
      if (await this.#gitBusy() || !this.#prefix && !plan && !await this.#git("diff", "--cached", "--quiet").then(() => true, () => false)) throw new Error(`${halfDone}，先处理完才能撤销`);
      const head = await this.#git("rev-parse", "HEAD");
      const target = privateChange ?? current;
      const tree = await this.#mergedTree(target, head, await this.#parent(target)).catch(() => "");
      if (!tree || tree === await this.#git("rev-parse", head + "^{tree}")) throw new Error(undoConflict);
      await this.#applyUndo(planRef, plan, head, target, tree, title);
      const written = await receipt();
      if (!written) throw new Error("未能核实这次撤销的提交，请检查笔记历史");
      return this.#committed(written);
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
    const branch = await this.#git("symbolic-ref", "HEAD");
    const tracking = await this.#git("for-each-ref", "--format=%(upstream:remotename)%00%(upstream:remoteref)%00%(push:remotename)", branch);
    const [remote, ref, pushRemote] = tracking.split("\0");
    if (!remote || !ref?.startsWith("refs/heads/")) return "这次改动还在主 Mac 上，没有可同步的上游分支";
    if (pushRemote && pushRemote !== remote) return "已配置的推送目标与上游不同，这次改动留在主 Mac 上";
    // Only this branch is shared. A repository's mirror or wildcard push configuration
    // must never publish the original notes kept in refs/dou or other private work.
    const push = () => this.#git("-c", `remote.${remote}.mirror=false`, "push", "--quiet", "--no-follow-tags", "--", remote, "HEAD:" + ref).then(() => "", errorMessage);
    if (!await push()) return "";
    const unsynced = (error: string) => {
      console.error("Dou could not push ~/AI:", error);
      return "这次改动没同步出去，还在主 Mac 上";
    };
    if (await this.#gitBusy()) return "笔记历史里还有进行中的操作，这次改动暂未同步";
    try {
      await this.#git("pull", "--rebase", "--quiet");
    } catch (error) {
      return this.#git("rebase", "--abort").then(() => "别处也改了同一段，这次改动先留在主 Mac 上", () => unsynced(errorMessage(error)));
    }
    const failed = await push();
    return failed && unsynced(failed);
  }

  #indexClean(paths: readonly string[], revision?: string) {
    return this.#git("diff", "--cached", "--quiet", "--ita-visible-in-index", ...(revision ? [revision] : []),
      "--", ...(this.#prefix ? paths : [])).then(() => true, () => false);
  }

  async #assertWriteReady(path: string) {
    if (!await this.#indexClean([path]) || this.#prefix && await this.#gitBusy()) {
      throw new Error(`${halfDone}，请先处理暂存的改动，这篇笔记尚未写入`);
    }
  }

  // Lock HEAD before Git merges just this commit's delta into the live index.
  // read-tree owns index.lock and preserves staged entries on all unchanged paths.
  async #publishTree(parent: string, written: string, title: string, paths: readonly string[], alreadyStaged = false,
    { original, prepared, pinned }: { original?: string; prepared?: () => void; pinned?: boolean } = {}) {
    const base = parent || await this.#git("hash-object", "-w", "-t", "tree", "/dev/null");
    const preserve = original ? `create ${originalRef(original)} ${written}\n` : "";
    const pin = pinned ? pendingCommitRef(written) : "";
    if (pin) await this.#git("update-ref", pin, written);
    const mergeIndex = async () => {
      if (await this.#gitBusy()) throw new Error(halfDone);
      if (alreadyStaged && await this.#indexClean(paths, written)) return;
      if (!await this.#indexClean(paths, base)) throw new Error(halfDone);
      prepared?.();
      await this.#git("read-tree", "-i", "-m", base, written);
    };
    await new Promise<void>((resolve, reject) => {
      let failure: unknown;
      const git = execFile("git", this.#gitArgs(["update-ref", "-m", title, "--stdin"]), { timeout: 60_000 },
        (error, _stdout, stderr) => {
          if (failure) reject(failure);
          else if (error) reject(Object.assign(new Error(stderr.trim() || error.message), { code: error.code }));
          else resolve();
        });
      const output = git.stdout!;
      const input = git.stdin!;
      let replies = "";
      const prepared = (chunk: string) => {
        replies += chunk;
        if (!replies.includes("prepare: ok\n")) return;
        output.off("data", prepared);
        void mergeIndex().then(() => input.end("commit\n"), error => { failure = error; input.end("abort\n"); });
      };
      output.setEncoding("utf8").on("data", prepared);
      input.on("error", () => {}); // An early Git exit is reported by its callback.
      const release = pin ? `delete ${pin} ${written}\n` : "";
      input.write(`start\nupdate HEAD ${written} ${parent || "0".repeat(written.length)}\n${preserve}${release}prepare\n`);
    }).catch(async error => {
      if (pin) await this.#git("update-ref", "-d", pin, written).catch(() => {});
      throw error;
    });
  }

  commit(paths: readonly string[], subject: string, body: string,
    task: Pick<TaskCommit, "originals" | "originalPaths" | "noteWrites"> & { pendingRevision?: string } = {},
    preparing?: (revision: string, savedPaths: string[]) => void) {
    return this.#serial(async () => {
      if (!paths.length || !await this.#isGitRepo()) {
        if (task.pendingRevision) throw new Error("找不到重启前保存的笔记版本，请核对笔记历史");
        return;
      }
      if (this.#prefix) for (const path of paths) this.#repoPath(path);
      if (task.pendingRevision) {
        const written = task.pendingRevision;
        if (!this.#prefix || !/^(?:[0-9a-f]{40}|[0-9a-f]{64})$/u.test(written) ||
            await this.#gitRaw("show", "-s", "--format=format:%B", written).catch(() => undefined) !== commitMessage(subject, body)) {
          throw new Error("无法核实重启前为这件事准备的笔记版本，请核对笔记历史");
        }
        const changed = (await this.#gitRaw("diff-tree", "--root", "--no-commit-id", "--no-renames", "--no-relative", "--name-only", "-r", "-z", written)).split("\0").filter(Boolean);
        if (changed.some(path => !paths.includes(this.#notePath(path) ?? ""))) throw new Error("这次记录的文件与原任务不符，请核对笔记历史");
        const head = await this.#git("rev-parse", "--verify", "HEAD").catch(() => "");
        if (!head || !await this.#ancestor(written, head)) {
          const parent = await this.#git("show", "-s", "--format=%P", written);
          if (head !== parent) {
            await this.#git("update-ref", "-d", pendingCommitRef(written), written).catch(() => {});
            throw new Error("重启期间笔记已有另一笔提交，已保留现有改动，请核对笔记历史");
          }
          await this.#publishTree(parent, written, subject, paths, true, { original: task.originalPaths?.length ? task.originals : undefined, pinned: true });
        }
        return { ...await this.#committed(written), originalPaths: [...(task.originalPaths ?? [])] };
      }
      if (!await this.#indexClean(paths)) throw new Error(halfDone);
      const changed = [];
      const savedPaths = [];
      for (const path of paths) {
        if (!await this.#noteChanged(task, path)) continue;
        if (task.originalPaths?.includes(path)) savedPaths.push(path);
        changed.push(path);
      }
      if (!changed.length) return;
      const parent = await this.#git("rev-parse", "--verify", "HEAD").catch(() => "");
      const stage = async (index?: string) => {
        const writes = task.noteWrites ?? {};
        const disk = changed.filter(path => !Object.hasOwn(writes, path));
        if (disk.length) await this.#runGit(["add", "--", ...disk], undefined, index);
        const entries = changed.filter(path => Object.hasOwn(writes, path)).map(path => `${writes[path]}\t${this.#repoPath(path)}\0`);
        if (entries.length) await this.#runGit(["update-index", "-z", "--index-info"], entries.join(""), index);
      };
      if (this.#prefix) {
        const temp = await mkdtemp(join(tmpdir(), "dou-commit-"));
        try {
          const index = join(temp, "index");
          const base = parent ? await this.#git("rev-parse", parent + "^{tree}") : await this.#git("hash-object", "-w", "-t", "tree", "/dev/null");
          await this.#runGit(["read-tree", base], undefined, index);
          await stage(index);
          const tree = (await this.#runGit(["write-tree"], undefined, index)).trim();
          if (!savedPaths.length && tree === base) return;
          const written = (await this.#runGit(["commit-tree", tree, ...(parent ? ["-p", parent] : [])], commitMessage(subject, body))).trim();
          await this.#publishTree(parent, written, subject, changed, false, {
            original: savedPaths.length ? task.originals : undefined, pinned: !!preparing, prepared: preparing && (() => preparing(written, savedPaths)),
          });
          return { ...await this.#committed(written), originalPaths: savedPaths };
        } catch (error) {
          if (!(error as NodeJS.ErrnoException)?.code) throw error;
          console.error("Dou could not record its note change:", errorMessage(error));
          throw new Error("记录改动时出错了，请核对笔记和版本历史");
        } finally { await rm(temp, { recursive: true, force: true }); }
      }
      try {
        await stage();
        if (!savedPaths.length && await this.#indexClean(changed)) return;
        await this.#git("commit", "--quiet", ...(savedPaths.length ? ["--allow-empty"] : []), "--cleanup=verbatim", "--message", subject, "--message", body);
      } catch (error) {
        await this.#git("reset", "--quiet", "--", ...changed).catch(() => {});
        console.error("Dou could not commit to ~/AI:", errorMessage(error));
        throw new Error("记录改动时出错了，笔记里的改动还在");
      }
      // A post-commit hook or another editor can have committed again before git returned.
      const ours = async (candidate: string) => await this.#git("show", "-s", "--format=%P", candidate) === parent &&
        await this.#gitRaw("show", "-s", "--format=format:%B", candidate) === commitMessage(subject, body);
      const head = await this.#git("rev-parse", "HEAD");
      let written = head;
      if (!await ours(head)) {
        const matches = [];
        for (const candidate of await this.#candidates(subject.split("\n")[0]!)) if (await ours(candidate)) matches.push(candidate);
        if (matches.length !== 1) throw new Error("未能核实这次记录的提交，请检查笔记历史");
        written = matches[0]!;
      }
      // Sync may rebase the task. Keep the version its private preimages were based on.
      if (savedPaths.length && task.originals) await this.#git("update-ref", originalRef(task.originals), written, "");
      return { ...await this.#committed(written), originalPaths: savedPaths };
    });
  }
}
