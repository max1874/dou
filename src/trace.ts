import { appendFileSync, mkdirSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";

const keepDays = 14;

export type Entry = { time: string; task: number; kind: string } & Record<string, unknown>;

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
}
