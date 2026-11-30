import { execFile } from "node:child_process";
import { constants } from "node:fs";
import { lstat, mkdir, mkdtemp, open, readdir, realpath, rename, rm, stat, writeFile } from "node:fs/promises";
import type { BigIntStats } from "node:fs";
import { extname, isAbsolute, join, relative } from "node:path";
import { errorMessage } from "./harness.ts";
import { next, parseSchedule, scheduleNote, when } from "./schedule.ts";
import type { Job } from "./schedule.ts";

export const roots = ["AGENTS.md", "INDEX.md"] as const;
const noteLimit = 4 << 20;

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
const protectedName = (path: string) => /^(agents|claude)\.md$/iu.test(path.split("/").at(-1) ?? "");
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
  #context = "";
  #last: Promise<unknown> = Promise.resolve();

  private constructor(root: string, identity: BigIntStats) {
    this.#root = root;
    this.#identity = identity;
  }

  get root(): string {
    return this.#root;
  }

  static async open(directory: string) {
    const root = await realpath(directory);
    const identity = await stat(root, { bigint: true });
    if (!identity.isDirectory()) throw new Error("工作区必须是目录");
    const workspace = new Workspace(root, identity);
    await workspace.context();
    return workspace;
  }

  // The first Mac setup adopts only the chosen folder. Publish the initial Git
  // history after the baseline commit succeeds, so a failed setup can be retried.
  async prepareHistory(name = "", email = "") {
    const ensureIdentity = async (args: string[]) => {
      const configured = async (key: string) => this.#git(...args, "config", "--get", key).catch(() => "");
      const [oldName, oldEmail] = await Promise.all([configured("user.name"), configured("user.email")]);
      if (oldName && oldEmail) return;
      if (!name.trim() || /[<>\r\n]/u.test(name) || !/^[^\s<>@]+@[^\s<>@]+$/u.test(email.trim())) {
        throw Object.assign(new Error("这份笔记还没有版本署名。请填写你的姓名和邮箱。"), { code: "DOU_GIT_IDENTITY" });
      }
      await this.#git(...args, "config", "--local", "user.name", name.trim());
      await this.#git(...args, "config", "--local", "user.email", email.trim());
    };
    const root = await this.#git("rev-parse", "--show-toplevel").catch(() => "");
    if (root === this.#root) return ensureIdentity([]);
    if (root) throw new Error("这份笔记属于另一个 Git 仓库。请选择整个仓库，或选择独立的笔记文件夹。");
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
      await rename(gitDir, join(this.#root, ".git"));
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
      return { path: resolved, text: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buffer.subarray(0, size)) };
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
    const temporary = join(directory, `.${name}.dou`);
    await rm(temporary, { force: true });
    await writeFile(temporary, content, { flag: "wx", mode: info ? info.mode & 0o777 : 0o644 });
    await rename(temporary, join(directory, name));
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
    const citation = { path: note.path, line: matches[0]!, quote };
    const current = citations.flatMap(prior => {
      if (prior.path !== note.path) return [prior];
      if (prior.quote === quote) return [citation];
      const found = matchingLines(prior.quote);
      return found.length === 1 ? [{ ...prior, line: found[0]! }] : [];
    });
    if (!current.includes(citation)) current.push(citation);
    if (current.length > 8) throw new Error("this answer already has 8 citations");
    citations.splice(0, citations.length, ...current);
    return citation;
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

  // A whole note, for an app that shows a cited line in place.
  note(path: string) {
    return this.#read(path, noteLimit);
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
    return new Promise<string>((resolve, reject) =>
      execFile("git", ["--literal-pathspecs", "-C", this.#root, ...args], { timeout: 60_000 }, (error, stdout, stderr) =>
        error ? reject(new Error(stderr.trim().split("\n").at(-1) || error.message)) : resolve(stdout.trim())));
  }

  #gitRaw(...args: string[]) {
    return new Promise<string>((resolve, reject) =>
      execFile("git", ["--literal-pathspecs", "-C", this.#root, ...args], { timeout: 60_000 }, (error, stdout, stderr) =>
        error ? reject(new Error(stderr.trim().split("\n").at(-1) || error.message)) : resolve(stdout)));
  }

  #isGitRepo() {
    return this.#git("rev-parse", "--is-inside-work-tree").then(v => v === "true", () => false);
  }

  async #statusEntries(): Promise<{ code: string; path: string }[]> {
    if (!await this.#isGitRepo()) return [];
    const raw = await this.#gitRaw("status", "--porcelain", "-z", "--untracked-files=all");
    const tokens = raw.split("\0").filter(Boolean);
    const out: { code: string; path: string }[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const entry = tokens[i]!;
      const code = entry.slice(0, 2);
      const path = entry.slice(3);
      out.push({ code, path });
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
    const asked = named.length ? named : stranded;
    const kept = asked.filter(path => !unfinished.includes(path) && !protectedName(path) && !(path === scheduleNote && unreadable));
    return { kept, left: asked.filter(path => !kept.includes(path)) };
  }

  async #restore(path: string, untracked: boolean) {
    if (untracked) await rm(join(this.#root, path), { force: true });
    else await this.#git("checkout", "--", path);
  }

  // SDK-agnostic post-turn reconciliation: finds all workspace notes changed by ANY harness (`dou-sdk`, `claude-sdk`, `codex-sdk`),
  // reverts any unauthorized edit to protected files (AGENTS.md/CLAUDE.md) or invalid 定时任务.md, and computes schedule events.
  // A file already changed when the task began belongs to someone else, unless the task wrote it itself (`written`): left out, a
  // note that two tasks edited at once stayed uncommitted, and so did every later edit to it (2026-11-23 to 11-26).
  reconcile(baselineDirty: ReadonlySet<string>, beforeSchedule: readonly Job[], written: readonly string[] = []): Promise<ReconcileResult> {
    return this.#serial(async () => {
      const entries = (await this.#statusEntries()).filter(e => !baselineDirty.has(e.path) || written.includes(e.path));
      const changes: string[] = [];
      const events: string[] = [];
      const revertedProtected: string[] = [];
      const invalidSchedule: string[] = [];

      for (const entry of entries) {
        const untracked = entry.code === "??";
        if (protectedName(entry.path)) {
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
    const matches = [];
    for (const candidate of await this.#candidates(subject)) {
      if (await this.#gitRaw("show", "-s", format, candidate) !== signature) continue;
      if (await this.#appliedToParent(parent, original, candidate)) matches.push(candidate);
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

  // Upgrade a short ID only when it names exactly one object, then verify the actual task commit.
  revert(hash: string, task: TaskCommit) {
    return this.#serial(async () => {
      const original = /^[a-f\d]{4,64}$/u.test(hash) ? await this.#git("rev-parse", "--disambiguate=" + hash) : "";
      if (!/^(?:[a-f\d]{40}|[a-f\d]{64})$/u.test(original) || await this.#git("cat-file", "-t", original) !== "commit") throw new Error(unknownRevision);
      const body = await this.#gitRaw("show", "-s", "--format=format:%B", original);
      const paths = (await this.#gitRaw("diff-tree", "--root", "--no-commit-id", "--no-renames", "--name-only", "-r", "-z", original)).split("\0").filter(Boolean);
      if (body !== commitMessage(taskCommitSubject(task), task.prompt) || !paths.length || !paths.every(path => task.changes.includes(path))) throw new Error(unknownRevision);
      const current = await this.#inHistory(original);
      // Git writes the ID of the actual (possibly rebased) commit into the receipt.
      // Match the entire inverse tree, so quoting the message isn't enough evidence.
      const title = `Revert "${await this.#git("show", "-s", "--format=%s", original)}"`;
      const receipt = async () => {
        const matches = [];
        for (const candidate of await this.#candidates(title)) {
          const text = await this.#gitRaw("show", "-s", "--format=format:%B", candidate);
          if (!text.startsWith(title + "\n\n")) continue;
          const source = /^This reverts commit ([a-f\d]{40}|[a-f\d]{64})\.\n$/u.exec(text.slice(title.length + 2))?.[1];
          if (!source || source !== original && source !== current &&
              (!current || await this.#inHistory(source).catch(() => undefined) !== current)) continue;
          if (await this.#appliedToParent(source, await this.#parent(source), candidate)) matches.push(candidate);
        }
        if (matches.length > 1) throw new Error(unknownRevision);
        return matches[0];
      };
      const existing = await receipt();
      if (existing) return this.#committed(existing, false);
      if (!current) throw new Error(unknownRevision);
      if (await this.#gitBusy() || !await this.#git("diff", "--cached", "--quiet").then(() => true, () => false)) throw new Error(`${halfDone}，先处理完才能撤销`);
      const head = await this.#git("rev-parse", "HEAD");
      const tree = await this.#mergedTree(current, head, await this.#parent(current)).catch(() => "");
      if (!tree || tree === await this.#git("rev-parse", head + "^{tree}")) throw new Error(undoConflict);
      try {
        await this.#git("-c", "revert.reference=false", "revert", "--no-edit", current);
      } catch {
        const pending = await this.#git("rev-parse", "--verify", "REVERT_HEAD").catch(() => "");
        if (pending === current && head === await this.#git("rev-parse", "HEAD")) await this.#git("revert", "--abort");
        throw new Error(undoConflict);
      }
      const written = await receipt();
      if (!written) throw new Error("未能核实这次撤销的提交，请检查笔记历史");
      return this.#committed(written);
    });
  }

  #shared() {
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

  commit(paths: readonly string[], subject: string, body: string) {
    const clean = () => this.#git("diff", "--cached", "--quiet").then(() => true, () => false);
    return this.#serial(async () => {
      if (!await this.#isGitRepo()) return;
      if (!await clean()) throw new Error(halfDone);
      const parent = await this.#git("rev-parse", "--verify", "HEAD").catch(() => "");
      try {
        await this.#git("add", "--", ...paths);
        if (await clean()) return;
        await this.#git("commit", "--quiet", "--cleanup=verbatim", "--message", subject, "--message", body);
      } catch (error) {
        await this.#git("reset", "--quiet", "--", ...paths).catch(() => {});
        console.error("Dou could not commit to ~/AI:", errorMessage(error));
        throw new Error("记录改动时出错了，笔记里的改动还在");
      }
      // A post-commit hook or another editor can have committed again before git returned.
      const ours = async (candidate: string) => await this.#git("show", "-s", "--format=%P", candidate) === parent &&
        await this.#gitRaw("show", "-s", "--format=format:%B", candidate) === commitMessage(subject, body);
      const head = await this.#git("rev-parse", "HEAD");
      if (await ours(head)) return this.#committed(head);
      const matches = [];
      for (const candidate of await this.#candidates(subject.split("\n")[0]!)) if (await ours(candidate)) matches.push(candidate);
      if (matches.length !== 1) throw new Error("未能核实这次记录的提交，请检查笔记历史");
      return this.#committed(matches[0]!);
    });
  }
}
