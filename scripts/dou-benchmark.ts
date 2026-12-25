// Says a fixed set of real messages to Dou again and prints what comes back, so a change to how Dou answers or records is
// measured on the same messages before and after instead of judged from the next complaint.
//
// It is not Max's Dou: the real service runs on a copy of the notes with no remote, checked out as the notes were when each
// message was said, with the conversation as it was just before it and its clock set to that moment, a live model, no
// Feishu, and commands that would act outside the notes refused (DOU_EXEC=readonly). Run it on the Mac that holds the real
// state and notes.
//
// Usage: node scripts/dou-benchmark.ts <set.json> [--only id,id] [--runs N] [--code <another checkout of this repo>] [--notes <folder>]
//
// The set is the user's own messages and stays outside this repo (Max's: ~/.config/dou/benchmark/set.json on the primary Mac):
//   { "notes": "<the notes repository, a folder of the home directory>", "memory": "<state>/memory", "env": "<file with DOU_API_KEY, DOU_BASE_URL, DOU_MODEL>",
//     "images": "<directory of the images the messages carry>", "afterCommit": ["node", "scripts/md_map.ts", "--write"],
//     "cases": [{ "id": "box-6", "kind": "record", "at": "2026-11-25T23:34:40+08:00", "say": [
//       { "images": ["….jpg"], "was": 982 }, { "text": "这个是6号", "gap": 7 }, { "text": "6号箱里有什么", "later": true }] }] }
// `at` picks the notes (the last commit before it) and the conversation (what was said before it). A message with `gap` is
// said that many seconds after the one before, without waiting for an answer; one without is said once the one before is
// answered; one marked `later` is a later task, two days on, which no longer has the earlier ones of its case in view, only
// the notes and what memory can recall. `was` is the length of the reply it really got, and `kind` on a message overrides its case's.
// `cites` names the note its answer must quote, for a question whose answer is in the notes. `afterCommit` is what the notes repository does on
// its own after a push (Max's regenerates its index), run on the copy after each commit.
// `--notes` lays a folder of notes over each copy, for what Dou knows today and did not when the message was said (Howto/).
import { execFileSync, spawn } from "node:child_process";
import type { ChildProcess } from "node:child_process";
import { createHash } from "node:crypto";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

type Expect = {
  writes?: string[];
  forbids?: string[];
  cites?: string;
  /** What it must have turned to (a Howto note, a skill), as a pattern over the name and arguments of each call that worked. */
  uses?: string;
  noWeb?: boolean;
  maxQuestions?: number;
  mustMatch?: string[];
  mustNotMatch?: string[];
};
type Step = { text?: string; images?: string[]; gap?: number; later?: boolean; kind?: string; was?: number; cites?: string; expect?: Expect };
type Case = { id: string; kind: string; at: string; say: Step[] };
type Benchmark = { notes: string; memory: string; env: string; images: string; afterCommit?: string[]; cases: Case[] };
type Call = { task: number; kind: string; name: string; arguments: string; error?: string };
type Said = { at: number; prompt: string; reply: string; topic?: string };
type Item = { task: number | null; prompt: string; status: string; text: string; changes: string[]; commit: string; took: number | null;
  citations: { path: string; line: number; quote: string }[]; steps: unknown[]; links: unknown[] };

const { values: options, positionals } = parseArgs({ allowPositionals: true, options: { only: { type: "string" }, code: { type: "string" }, runs: { type: "string" }, notes: { type: "string" } } });
if (!positionals[0]) throw new Error("usage: node scripts/dou-benchmark.ts <set.json> [--only id,id] [--runs N] [--code <checkout>] [--notes <folder>]");
const runs = options.runs === undefined ? 1 : Number(options.runs);
if (!Number.isSafeInteger(runs) || runs < 1) throw new Error("--runs must be a positive integer");
const set = JSON.parse(readFileSync(positionals[0], "utf8")) as Benchmark;
const code = options.code ?? join(dirname(fileURLToPath(import.meta.url)), "..");
const only = options.only?.split(",");
const cases = set.cases.filter(({ id }) => !only || only.includes(id));

function checkExpect(expect: Expect | undefined, item: Item, calls: Call[], questions: number): string[] | undefined {
  if (!expect) return undefined;
  const failures: string[] = [];
  if (item.status !== "已完成") failures.push(`status=${item.status}`);
  for (const path of expect.writes ?? []) {
    if (!item.changes.includes(path)) failures.push(`missing write ${path}`);
  }
  for (const path of expect.forbids ?? []) {
    if (item.changes.includes(path)) failures.push(`forbidden write ${path}`);
  }
  if (expect.cites && !item.citations.some(({ path }) => path === expect.cites)) {
    failures.push(`missing citation ${expect.cites}`);
  }
  if (expect.uses && !calls.some(call => !call.error && new RegExp(expect.uses!, "u").test(`${call.name} ${call.arguments}`))) {
    failures.push(`did not turn to /${expect.uses}/`);
  }
  if (expect.noWeb && item.links.length > 0) failures.push(`unexpected web links (${item.links.length})`);
  if (expect.maxQuestions !== undefined && questions > expect.maxQuestions) {
    failures.push(`questions ${questions} > ${expect.maxQuestions}`);
  }
  for (const pattern of expect.mustMatch ?? []) {
    if (!new RegExp(pattern, "u").test(item.text)) failures.push(`missing /${pattern}/`);
  }
  for (const pattern of expect.mustNotMatch ?? []) {
    if (new RegExp(pattern, "u").test(item.text)) failures.push(`matched forbidden /${pattern}/`);
  }
  return failures;
}

// Under /tmp, not the per-user temporary folder: the service's local socket must fit in a path of 103 bytes.
const rig = mkdtempSync("/tmp/dou-benchmark.");
// The service's home is a folder of links to the real home's entries, except that the notes' name leads to the copy. Dou's
// rules and habits name the notes by their path (~/AI), and a command that read that path put today's notes into the answer
// to a message of three days before.
const home = join(rig, "home");
mkdirSync(home);
const notes = join(home, basename(set.notes));
for (const name of readdirSync(homedir())) if (name !== basename(set.notes)) symlinkSync(join(homedir(), name), join(home, name));
execFileSync("git", ["clone", "--quiet", "--local", "--no-checkout", set.notes, notes]);
const git = (...args: string[]) => execFileSync("git", ["-C", notes, ...args], { encoding: "utf8", maxBuffer: 64 << 20 }).trim();
const tip = git("rev-parse", "HEAD");
// Nothing the copy commits can reach the real notes.
git("remote", "remove", "origin");
const base = join(rig, "s");
const state = join(base, createHash("sha256").update(realpathSync(notes)).digest("hex").slice(0, 20));
// Only the model settings: with the Feishu ones a second Dou would answer the user's chat.
const model: Record<string, string> = {};
for (const line of readFileSync(set.env, "utf8").split("\n")) {
  const found = /^(?:export\s+)?(DOU_API_KEY|DOU_BASE_URL|DOU_MODEL)=(.*)$/u.exec(line.trim());
  if (found) model[found[1]!] = found[2]!.replace(/^(['"])(.*)\1$/u, "$2");
}
const said = readdirSync(set.memory).filter(name => name.endsWith(".jsonl")).sort()
  .flatMap(name => readFileSync(join(set.memory, name), "utf8").split("\n").filter(Boolean).map(line => JSON.parse(line) as Said));
const day = (time: number) => new Date(time + 8 * 3600_000).toISOString().slice(0, 10);
// The service is told it is the moment the message was said: with today's clock it answered a message of three days ago as
// one repeated three days later ("你三天前就记过了").
const clock = join(rig, "clock.mjs");
writeFileSync(clock, `const offset = Number(process.env.BENCHMARK_CLOCK), Real = Date;
globalThis.Date = class Date extends Real {
  constructor(...args) { if (args.length) super(...args); else super(Real.now() + offset); }
  static now() { return Real.now() + offset; }
};\n`);
for (const signal of ["SIGINT", "SIGTERM"] as const) process.once(signal, () => { rmSync(rig, { recursive: true, force: true }); process.exit(1); });
const port = 18000 + Math.floor(Math.random() * 1000);
let token = "";
const api = async (method: string, path: string, body?: object) => (await fetch(`http://127.0.0.1:${port}${path}`, {
  method, headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" }, ...body ? { body: JSON.stringify(body) } : {} })).json();

// What the run cost: every request to the model is in the trace of the state about to be cleared.
const spent = { calls: 0, prompt: 0, cached: 0, completion: 0 };
function tally() {
  let names: string[] = [];
  try { names = readdirSync(join(state, "trace")); } catch {}
  for (const line of names.flatMap(name => readFileSync(join(state, "trace", name), "utf8").split("\n").filter(Boolean))) {
    const { kind, usage } = JSON.parse(line) as { kind: string; usage?: { prompt_tokens?: number; completion_tokens?: number; prompt_cache_hit_tokens?: number } };
    if (kind !== "model") continue;
    spent.calls++;
    spent.prompt += usage?.prompt_tokens ?? 0;
    spent.cached += usage?.prompt_cache_hit_tokens ?? 0;
    spent.completion += usage?.completion_tokens ?? 0;
  }
}

// The conversation as it stood before `at`: the newest turns Dou is shown, and everything memory can recall. `nextID` keeps
// task numbers going when a case starts its later task.
function seed(at: number, nextID: number) {
  tally();
  rmSync(base, { recursive: true, force: true });
  mkdirSync(join(state, "memory"), { recursive: true, mode: 0o700 });
  execFileSync("chmod", ["700", base, state]);
  const before = said.filter(turn => turn.at < at);
  for (const name of new Set(before.map(turn => day(turn.at)))) {
    writeFileSync(join(state, "memory", name + ".jsonl"), before.filter(turn => day(turn.at) === name).map(turn => JSON.stringify(turn) + "\n").join(""), { mode: 0o600 });
  }
  const history = before.filter(turn => !turn.topic).slice(-20).map(turn => ({ ...turn, size: Buffer.byteLength(turn.prompt) + Buffer.byteLength(turn.reply) }));
  while (history.reduce((bytes, turn) => bytes + turn.size, 0) > 24 << 10) history.shift();
  writeFileSync(join(state, "state.json"), JSON.stringify({ version: 1, workspace: realpathSync(notes), history, nextID, tasks: [], topics: [],
    schedule: {}, outbox: [], notices: [], stranded: [] }), { mode: 0o600 });
}

async function launch(now: number) {
  const service = spawn(process.execPath, ["--import", clock, join(code, "src/client.ts"), "--serve", "--workspace", notes], {
    stdio: ["pipe", "ignore", "inherit"],
    env: { HOME: home, PATH: process.env.PATH, TMPDIR: process.env.TMPDIR, DOU_STATE_DIR: base, DOU_HTTP: `127.0.0.1:${port}`, DOU_EXEC: "readonly",
      BENCHMARK_CLOCK: String(now - Date.now()), ...model },
  });
  for (let tries = 0; tries < 100; tries++) {
    await delay(200);
    try {
      token = JSON.parse(readFileSync(join(state, "app.json"), "utf8")).token;
      if ((await fetch(`http://127.0.0.1:${port}/v1/snapshot`, { headers: { Authorization: "Bearer " + token } })).ok) return service;
    } catch {}
  }
  service.kill("SIGTERM");
  throw new Error("the service did not start");
}
const close = async (service: ChildProcess) => {
  const gone = new Promise(resolve => service.once("exit", resolve));
  service.kill("SIGTERM");
  await gone;
};

const say = async ({ text = "", images = [] }: Step) => (await api("POST", "/v1/messages",
  { text, images: images.map(name => readFileSync(join(set.images, name)).toString("base64")) }) as { task: number }).task;
// A task's status says it ended before its changes are committed; its trace says so after.
const ended = async (id: number) => {
  for (let waited = 0; waited < 600; waited++) {
    await delay(1500);
    if (!readdirSync(join(state, "trace")).some(name => readFileSync(join(state, "trace", name), "utf8").includes(`"task":${id},"kind":"end"`))) continue;
    return ((await api("GET", "/v1/snapshot")) as { items: Item[] }).items.find(item => item.task === id)!;
  }
  throw new Error(`task ${id} did not end in 15 minutes`);
};
// How many characters of the reply stand word for word, eight or more in a row, in what the task added to the notes.
function repeated(reply: string, added: string) {
  const [text, note] = [reply, added].map(value => value.replace(/\s+/gu, ""));
  let count = 0;
  for (let from = 0; from < text!.length;) {
    let length = 0;
    while (from + length < text!.length && note!.includes(text!.slice(from, from + length + 1))) length++;
    if (length >= 8) count += length;
    from += Math.max(length, 1);
  }
  return count;
}

type Row = { run: number; id: string; kind: string; later: boolean; was?: number; item: Item; questions: number; echoed: number; fromNote: boolean; cited?: boolean; evalFailures?: string[] };
const rows: Row[] = [];
try {
  for (let run = 1; run <= runs; run++) {
  if (runs > 1) console.log(`\n════════ RUN ${run}/${runs} ════════`);
  for (const each of cases) {
    const at = Date.parse(each.at);
    const commit = git("rev-list", "-1", `--before=${Math.floor(at / 1000)}`, tip);
    git("checkout", "--quiet", "--force", "--detach", commit);
    git("clean", "--quiet", "-fd");
    if (options.notes) {
      // Files only: its repository would bring a remote back, and a link would lead to the notes it points at.
      cpSync(options.notes, notes, { recursive: true, dereference: true, filter: path => basename(path) !== ".git" });
      git("add", "--all");
      git("commit", "--quiet", "--allow-empty", "-m", "Notes laid over for the benchmark");
    }
    seed(at, 1000);
    let service = await launch(at);
    // The lines this case has added to the notes so far, by file: a later answer drawn from the notes cites one of them.
    const recorded = new Map<string, string>();
    try {
      for (let index = 0; index < each.say.length;) {
        const first = each.say[index]!;
        if (first.later) {
          const { nextID } = JSON.parse(readFileSync(join(state, "state.json"), "utf8"));
          await close(service);
          const kept = readdirSync(join(state, "memory")).map(name => [name, readFileSync(join(state, "memory", name), "utf8")] as const);
          seed(at, nextID);
          for (const [name, text] of kept) writeFileSync(join(state, "memory", name), text, { mode: 0o600 });
          service = await launch(at + 2 * 86_400_000);
        }
        // Messages said without waiting for an answer may become one task.
        const steps = [first];
        const tasks = [await say(first)];
        while (each.say[index + steps.length]?.gap !== undefined) {
          const next = each.say[index + steps.length]!;
          await delay(next.gap! * 1000);
          steps.push(next);
          tasks.push(await say(next));
        }
        index += steps.length;
        for (const task of new Set(tasks)) {
          const item = await ended(task);
          const mine = steps.filter((_, position) => tasks[position] === task);
          const hash = /已提交 ([0-9a-f]+)/u.exec(item.commit)?.[1];
          // Judged against what earlier tasks of the case recorded, before this task's own additions count.
          const fromNote = item.citations.some(({ path, quote }) => recorded.get(path)?.includes(quote));
          const owed = mine.find(step => step.cites ?? step.expect?.cites)?.cites ?? mine.find(step => step.expect?.cites)?.expect?.cites;
          const cited = owed === undefined ? undefined : item.citations.some(({ path }) => path === owed);
          const mergedExpect = mine.reduce<Expect | undefined>((acc, step) => step.expect ? {
            writes: [...(acc?.writes ?? []), ...(step.expect.writes ?? [])],
            forbids: [...(acc?.forbids ?? []), ...(step.expect.forbids ?? [])],
            cites: step.expect.cites ?? acc?.cites,
            uses: step.expect.uses ?? acc?.uses,
            noWeb: step.expect.noWeb ?? acc?.noWeb,
            maxQuestions: step.expect.maxQuestions ?? acc?.maxQuestions,
            mustMatch: [...(acc?.mustMatch ?? []), ...(step.expect.mustMatch ?? [])],
            mustNotMatch: [...(acc?.mustNotMatch ?? []), ...(step.expect.mustNotMatch ?? [])],
          } : acc, undefined);
          const tools = readdirSync(join(state, "trace")).flatMap(name => readFileSync(join(state, "trace", name), "utf8").split("\n").filter(Boolean))
            .map(line => JSON.parse(line) as Call)
            .filter(event => event.task === task && event.kind === "tool");
          // The one way left to read today's notes: naming the real folder in full.
          if (tools.some(event => JSON.stringify(event.arguments).includes(set.notes + "/"))) {
            console.log(`!! task ${task} of ${each.id} read the real notes by their full path; its reply does not count`);
          }
          // A reply standing in for the record. What the task's tools did says whether a write failed or none was tried.
          if (!item.changes.length && /^(?:好[，,]?\s*)?(?:已经?)?记(?:进|下|好|到|在)/u.test(item.text.trim())) {
            console.log(`!! task ${task} of ${each.id} says it recorded and changed nothing; its tools: ` +
              (tools.map(event => event.name + (event.error ? ` ✗ ${event.error.slice(0, 80)}` : "")).join(", ") || "none"));
          }
          let added = "";
          if (hash) {
            for (const path of item.changes) {
              const lines = git("show", "--format=", "--unified=0", hash, "--", path).split("\n").filter(line => /^\+(?!\+\+ )/u.test(line)).map(line => line.slice(1)).join("\n");
              recorded.set(path, (recorded.get(path) ?? "") + "\n" + lines);
              added += lines + "\n";
            }
            if (set.afterCommit) {
              try {
                execFileSync(set.afterCommit[0]!, set.afterCommit.slice(1), { cwd: notes, stdio: "ignore" });
              } catch {
                console.log(`!! what the notes regenerate after a push failed partway on the copy of ${each.at.slice(0, 10)}`);
              }
              // Whatever it wrote is committed, as the real one's is: left changed, it would be Dou's to find and report.
              git("add", "-A");
              if (git("status", "--short")) git("commit", "--quiet", "-m", "What the notes repository regenerates after a push");
            }
          }
          const questions = (item.text.replace(/https?:\/\/\S+/gu, "").match(/[?？]/gu) ?? []).length;
          const evalFailures = checkExpect(mergedExpect, item, tools, questions);
          const row: Row = { run, id: each.id, kind: first.later ? "later" : first.kind ?? each.kind, later: Boolean(first.later), item,
            was: mine.reduce<number | undefined>((sum, step) => step.was === undefined ? sum : (sum ?? 0) + step.was, undefined),
            questions, echoed: repeated(item.text, added), fromNote, cited, evalFailures };
          rows.push(row);
          console.log(`\n━━━ ${each.id}${runs > 1 ? ` (run ${run}/${runs})` : ""} · ${row.kind} · said ${each.at.slice(5, 16).replace("T", " ")} ━━━\n` +
            `said: ${mine.map(step => JSON.stringify(step.text ?? "") + (step.images?.length ? ` + ${step.images.length} image(s)` : "")).join(" then ")}\n` +
            `status: ${item.status} · ${Math.round((item.took ?? 0) / 1000)} s · ${item.steps.length} steps · reply ${item.text.length} chars` +
            `${row.was === undefined ? "" : ` (the real reply was ${row.was})`} · questions ${row.questions} · word for word from what it recorded ${row.echoed} chars\n` +
            `citations: ${item.citations.map(({ path, line }) => `${path}:${line}`).join(", ") || "none"}${first.later ? ` · cites what the case recorded: ${row.fromNote ? "yes" : "NO"}` : ""}` +
            (owed === undefined ? "" : ` · cites ${owed}: ${cited ? "yes" : "NO"}`) +
            ` · web pages: ${item.links.length} · changes: ${item.changes.join(", ") || "none"} · ${item.commit || "no commit"}\n` +
            (evalFailures === undefined ? "" : `eval: ${evalFailures.length ? `FAIL (${evalFailures.join("; ")})` : "PASS"}\n`) +
            (first.later ? item.citations.map(({ path, line, quote }) => `  原文 ${path}:${line} 「${quote}」\n`).join("") : "") +
            `reply:\n${item.text}`);
        }
      }
      const left = git("status", "--short");
      if (left) console.log(`\n!! ${each.id} left the notes changed and uncommitted:\n${left}`);
    } finally {
      await close(service);
    }
  }
  }

  const pad = (value: unknown, width: number) => String(value ?? "").padEnd(width);
  console.log("\n━━━ table ━━━\n" + ["case", "kind", "real", "reply", "?", "echo", "cites", "changed", "commit", "eval"].map((name, column) => pad(name, column ? 8 : 22)).join(""));
  const mark = (pass: boolean | undefined) => pass === undefined ? "" : pass ? " ✓" : " ✗";
  for (const { run, id, kind, was, item, questions, echoed, later, fromNote, cited, evalFailures } of rows) {
    const label = runs > 1 ? `${id}#${run}` : id;
    console.log(pad(label, 22) + [kind, was ?? "-", item.status === "已完成" ? item.text.length : item.status, questions, echoed,
      item.citations.length + mark(later ? fromNote : cited), item.changes.length, /已提交/u.test(item.commit) ? "yes" : item.changes.length ? "NO" : "-",
      evalFailures === undefined ? "-" : evalFailures.length ? "FAIL" : "PASS"]
      .map(value => pad(value, 8)).join(""));
  }
  const evaluated = rows.filter(row => row.evalFailures !== undefined);
  if (evaluated.length) {
    const passed = evaluated.filter(row => row.evalFailures!.length === 0).length;
    console.log(`eval: ${passed}/${evaluated.length} passed`);
    if (runs > 1) {
      for (const id of new Set(evaluated.map(row => row.id))) {
        const group = evaluated.filter(row => row.id === id);
        console.log(`  ${id}: ${group.filter(row => row.evalFailures!.length === 0).length}/${group.length} passed`);
      }
    }
    if (passed < evaluated.length) process.exitCode = 1;
  }
  const median = (values: number[]) => values.sort((a, b) => a - b)[Math.floor(values.length / 2)] ?? 0;
  for (const kind of new Set(rows.map(row => row.kind))) {
    const group = rows.filter(row => row.kind === kind);
    console.log(`${kind}: ${group.length} replies · median ${median(group.map(row => row.item.text.length))} chars` +
      ` (really ${median(group.flatMap(row => row.was ?? []))}) · more than one question in ${group.filter(row => row.questions > 1).length}` +
      ` · repeats 40+ chars of its note in ${group.filter(row => row.echoed >= 40).length}` +
      (kind === "later" ? ` · answered from what the case recorded in ${group.filter(row => row.fromNote).length}` : "") +
      (group.some(row => row.cited !== undefined) ? ` · cites the note it owes in ${group.filter(row => row.cited).length} of ${group.filter(row => row.cited !== undefined).length}` : ""));
  }
  tally();
  console.log(`model: ${model.DOU_MODEL} · ${spent.calls} requests · ${spent.prompt} prompt tokens (${spent.cached} from cache) · ${spent.completion} completion tokens`);
} finally {
  rmSync(rig, { recursive: true, force: true });
}
