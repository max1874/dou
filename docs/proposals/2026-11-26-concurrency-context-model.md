# Three open questions after the 2026-11-26 pass: a proposal, nothing built

Max asked for a written proposal with one recommendation each (2026-11-26). The numbers are from Dou's own trace on the primary Mac, 2026-11-19 to 11-26: 140 tasks, 721 requests to the model, 22.8 M prompt tokens of which 19.8 M came from the provider's cache, 0.29 M completion tokens. Prices are DeepSeek's published ones, read on 2026-11-26 (per million tokens, off-peak / peak; peak is 09:00–12:00 and 14:00–18:00 Beijing time on weekdays):

| Model | Input from cache | Input not from cache | Output |
| --- | --- | --- | --- |
| `deepseek-flash` (in use) | $0.003 / $0.006 | $0.15 / $0.30 | $0.60 / $1.20 |
| `deepseek-v4-pro` | $0.022 / $0.044 | $0.66 / $1.32 | $1.98 / $3.96 |

At those prices the eight days cost between $0.7 and $1.4 in all, about $3 to $5 a month.

## 1. Two tasks editing the same notes at once

**What can still happen.** One task is in the conversation and up to two more run in the background. A task that has run for 45 seconds moves to the background and keeps going; the next message then starts beside it. If both edit the same note, neither sees what the other intends, and the first to end commits the whole file, so its commit carries part of the other's work and undoing it undoes that part too. Nothing is lost and nothing stays uncommitted (the fix of 11-26, and the self-check reports anything that does).

**How often.** In the eight days, 14 pairs of tasks ran at the same time and one pair changed the same file: a photo and "硬盘的箱子在3号" twelve seconds apart on 11-23. That pair is one task now, because what is said before Dou has acted joins the message. Of the 43 tasks that moved to the background, 17 were pushed there by the next message, which no longer happens, and 26 ran past the time limit; 11 background tasks changed notes. Under today's rules the eight days hold no case of two tasks on one note. Since the new rules went live (11-26 15:27) no task has moved to the background at all.

**Options.** (a) Leave it and watch. (b) Make a task wait at `edit` or `write` while another running task has changed that note and not yet committed: about 30 lines in the workspace boundary, no change to what Max sees except that the second edit lands a little later. (c) Hold every new message while a background task has changed any note: simpler, and it gives up chatting while long work runs, which is one of Dou's two outcomes.

**Recommendation: (a) now, with a tripwire; (b) the first time it trips.** The case has not occurred under the current rules, so (b) would be built against a guess. The tripwire is cheap: two tasks whose times overlap and whose changes name the same file are visible in the trace. Recorded as a follow-up to read at each deploy.

## 2. The whole of AGENTS.md and INDEX.md in every request

**What is sent.** The first request of a task is about 24,000 tokens: Dou's own instructions (5.8 k characters), the notes' `AGENTS.md` (13 k characters), the root `INDEX.md` (1.8 k), the time, the list of installed skills (8.5 k), then up to twenty earlier turns (about 10 k characters) and the message. Requests after the first in the same task are almost entirely served from the cache, so nearly all the uncached input is first requests: about 15,000 uncached tokens per task.

**Why the cache stops where it does.** It is not `INDEX.md`. The cache covers a request only up to the first character that differs from an earlier one, and the current time, to the minute, sits in the middle of the prompt, ahead of the skills and the conversation. Two tasks in the same minute share 15–16 k tokens; any other pair shares 8.8 k, and 7.2 k after a note was changed, because the notes repository rewrites the last section of `AGENTS.md` ("最近 3 天改过的记录") after every push. The conversation would not hold either: it is a window of twenty turns, so at steady state every task drops the oldest turn and shifts everything after it.

**What it costs.** On `deepseek-flash`, about 2.1 M uncached first-request tokens in eight days: $0.3 to $0.6, or $1 to $2.5 a month. Moving the time to the end of the message and trimming the conversation in blocks instead of one turn at a time would recover most of that. On `deepseek-v4-pro` the same tokens would cost $5 to $10 a month.

**The part that is not about cost.** `AGENTS.md` is written for coding agents that start sessions in `~/AI`: of its 13 k characters, the sections Dou needs are who Max is, the directory map and the recent records. The rest (how to work in the repo, cross-repo rules, skill routing, how deliverables flow back) is what Dou's replies copied their report style from until the reply rules of 11-26 were made to ride with each message.

**Options.** (a) Leave it. (b) Reorder for the cache: time last, conversation trimmed in blocks; about 20 lines, no change in behaviour. (c) Give Dou its own short context file in the notes (who Max is, the map, the recent records) in place of the whole `AGENTS.md`, generated by the same script that writes `INDEX.md`.

**Recommendation: (a) on cost, since the saving is a dollar or two a month and reply speed is not a goal; decide (c) on quality, with the replay.** (c) is a change to what Dou knows about Max, so it is Max's to decide: the replay set can show whether replies and routing get better or worse without the coding-agent sections before anything ships. If the model changes to `deepseek-v4-pro` (question 3), do (b) with it.

## 3. `deepseek-flash` against a stronger model

**Why ask.** Every fix so far has been to the program and the prompt; the model has been the same throughout, and whether the remaining faults are its ceiling is not known. The replay shows some that rules have not moved: a short question answered in 800 characters, "接下来，3号" taken as a number for the last photo (as on the day), a fact put in a different file each run, a reply in English to a question in Chinese once in 35.

**The comparison.** The replay set as it stands: 30 real messages and 5 later questions, one run per model, same notes, same conversation, same code. Read side by side: record-only replies (length, questions, advice nobody asked for), answers from notes (right source line or not), and the photos (what it could make out). Measured on 11-26, one run on `deepseek-flash` is 140 to 170 requests, 3.7 to 4.6 M prompt tokens (nine tenths from cache) and 50 to 60 k completion tokens: $0.10 to $0.26. The same run on `deepseek-v4-pro`, same API and key with only the model name changed, would be $0.45 to $1.15. Running Dou on it every day would be about $11 to $22 a month at the eight days' volume, against $3 to $5 now.

**Decided: no comparison, Dou stays on `deepseek-flash`** (Max, 2026-11-26: "我不会切换的 dou agent 的模型变成 v4 pro，我设想的用户也不会"). The recommendation here had been one run on `deepseek-v4-pro`; it was run once that evening on a dialog answer Max had not meant as a yes (96 requests, about $0.58), and its result changes nothing he will decide. What it showed, kept so it is not measured again: `deepseek-v4-pro` refuses any request that carries DeepSeek's web search and does not read images on this API, so it could not be Dou's model as Dou is; on text it followed the reply rules without the advice and restating that `deepseek-flash` still adds in one or two replies of sixteen, so what remains there is how often the model follows the rules, not how they are written.
