import { parseSchedule } from "./schedule.ts";
import type { Job } from "./schedule.ts";

// Dou's own nightly job: what was settled in conversation lands in the notes even when no task wrote it down at the time,
// and an older statement of the same fact moves to the note's history instead of standing beside the new one. It is Dou's,
// not a line in the schedule note, because a folder that starts empty has no schedule note to carry it. It runs as any 做
// job does (a task with the usual tools, write locks and one commit), and says something only when it replaced a fact.
const brief = `每晚整理（Dou 自己的夜间任务，不是用户发来的消息）。Nobody is waiting: work through all of it.

1. Days to do: yesterday, and each of the two days before it, that has no \`Days/YYYY-MM-DD.md\` note yet. Read each whole day with \`dou-tool digest --day YYYY-MM-DD\`, continuing with --after until it is complete. Skip a day with no turns.
2. For each day write \`Days/YYYY-MM-DD.md\` in the user's language:
   ---
   description: YYYY-MM-DD 和 Dou 的对话：<that day's main subjects, one line>
   ---
   # YYYY-MM-DD
   ## 定下的事 — each thing the user decided, told you as a lasting fact about their life, or confirmed, with its time, followed by "→ \`<path>\`", the note where it is recorded.
   ## 没办完的 — what was asked or promised that day and is still open.
   ## 原话 — the user's own words on how to do something or what not to touch, verbatim, with their time.
   Leave out an empty section. Leave out small talk, your own reports and scheduled reminders, unless the user settled something in reply to them.
3. File: record each item under 定下的事 that no note holds yet where the root INDEX.md says that kind of thing goes: read the target note first and keep its structure and language; when no note fits, create a dedicated one with its description. Then give the item its "→ \`<path>\`".
4. Replace: when an item changes what a note already says (another date, amount, place, person, choice), edit that passage to say the new thing, and append the old wording to a "## 历史" section at the end of that note as "- <old wording>（<day the change was said> 起不再如此）". Never drop the old wording. When you cannot tell which of two statements is current, change neither.
5. Describe: when a note you changed now holds a kind of thing its description does not mention, update the description. When these days show that a thing goes by another name than a note about it uses (a brand, a nickname, what the user called it when you answered that nothing was recorded), search the notes for each of its names and add the missing ones where each of those notes names it. Only when the conversation or a note says the two are the same thing, never because they look alike.
6. Answers that fell short: go over your own replies of these days that said you have no record of something, do not know it or cannot find it, and those that asked the user for a fact about their own life or things. For each, search the notes and \`dou-tool recall\` again, by the other names it could go by and where the root INDEX.md says such a thing is kept. When the answer was already there before that reply (the time of the turn, or \`git log\` of the note, tells; what the user told you afterwards does not count), add it to that day's note under "## 没答上的": what the user asked, with its time; where the answer is, "→ \`<path>\`"; and why you missed it, one of 没去查, 名字不同, 笔记的描述没写, 查到了没看出来, or a few words of your own. Then mend what made it hard to find when 5 allows it: the missing name, the description. A reply that was right, or an answer that is nowhere, is left out, and so is the section when it is empty. Do not write to the user about these.
7. Still open: \`Me/关于我.md\` ends with "## 还没办完的", which you carry in every conversation. Bring it up to date from these days and the notes: add what the user still has to do or is waiting for; take out what is done, and what nothing has touched for two weeks. At most 8 lines, each saying what it waits for, with the day it was last heard of when no job watches it. Leave out questions of yours the user never answered, and what a daily reminder already says.
8. When today is a Monday, go over the rest of \`Me/关于我.md\` against the last seven \`Days/\` notes: correct what changed, add what will still be true in months, and drop what no longer is, one line each with the detail left in its own note, the whole note at most 2,000 characters. Keep every other line as it is worded. If the note does not exist, write it from what the notes and conversations hold: who the user is, what their words mean, how to talk to them, what not to touch. Then give each top-level folder missing from the root INDEX.md its line there saying what goes in it.

Record only what these days' conversations settled. Do not move, rename, split or merge notes, and do not reword anything else.
Answer NO_ALERT when you replaced no fact and nothing was unclear. Otherwise answer briefly in the user's language: one line per replaced fact (<what>：<old> → <new>), and at most one question about a statement you could not settle.`;

// 03:00 Beijing: the day has ended and the user is asleep.
const [job] = parseSchedule("- 每天 03:00 · 做「每晚整理」：整理前几天的对话").jobs;
if (!job) throw new Error("the nightly consolidation job does not parse");
export const consolidation: Job = { ...job, render: () => brief };
