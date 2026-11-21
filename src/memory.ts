import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { when } from "./schedule.ts";

export type Said = { at: number; prompt: string; reply: string };

const maxRecalled = 20;
const maxTextChars = 1500;
const beijing = 8 * 3600_000;
const dayOf = (time: number) => new Date(time + beijing).toISOString().slice(0, 10);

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
    } catch (error) {
      console.error("Dou could not keep what was said:", error);
    }
  }

  recall(args: { words?: unknown; day?: unknown }) {
    const words = typeof args.words === "string" ? args.words.toLowerCase().split(/\s+/u).filter(Boolean) : [];
    const day = typeof args.day === "string" ? args.day.trim() : "";
    if ((args.words !== undefined && typeof args.words !== "string") || (day && !/^\d{4}-\d\d-\d\d$/u.test(day)) || (!words.length && !day)) {
      throw new Error("invalid recall arguments: give words, a day as YYYY-MM-DD, or both");
    }
    const found: object[] = [];
    const days = readdirSync(this.#directory).filter(name => /^\d{4}-\d\d-\d\d\.jsonl$/u.test(name) && (!day || name === day + ".jsonl"))
      .sort().reverse();
    for (const name of days) {
      const lines = readFileSync(join(this.#directory, name), "utf8").split("\n").filter(Boolean).reverse();
      for (const line of lines) {
        let said: Said;
        try {
          said = JSON.parse(line);
        } catch {
          continue;
        }
        const combined = (said.prompt + "\n" + said.reply).toLowerCase();
        if (!words.every(word => combined.includes(word))) continue;
        const cut = (text: string) => text.length > maxTextChars ? text.slice(0, maxTextChars) + "…" : text;
        const daysAgo = Math.floor((Date.parse(dayOf(Date.now())) - Date.parse(dayOf(said.at))) / 86_400_000);
        found.push({
          time: when(said.at, 0),
          ago: daysAgo === 0 ? "today" : daysAgo === 1 ? "yesterday" : `${daysAgo} days ago`,
          user: cut(said.prompt),
          dou: cut(said.reply),
        });
        if (found.length === maxRecalled) return { turns: found, more: true };
      }
    }
    return { turns: found };
  }
}
