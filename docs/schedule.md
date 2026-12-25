# Scheduled tasks

The primary Mac runs the scheduled tasks agreed with Max on November 19.

## Why

Max wants to retire Hermes (Mac mini, Docker). Its chat is barely used (2 sessions in the last 14 days), but 26 scheduled jobs are on, and they are what keeps it alive. 24 of the 26 never call a model: each is a Python script with its data written into it (nine birthdays, six of them lunar, sit inside `birthday_reminder.py`), and none of that is in `~/AI`. That is the problem Dou exists to remove: an agent with its own memory that cannot be synced with `~/AI`. Max, 2026-11-19: "所以回来，我们需要给我们的 agent 加上定时任务的能力".

## What Max will see

- In Feishu or an app he says "每月 5 号提醒我换视频会员". Dou adds one line to the schedule note in `~/AI`, commits and pushes it like any other note change, and answers with the next time it will fire.
- At 08:00 on the 5th Dou says "该换视频会员了" in the conversation, and the iPhone shows it as a notification. Until 2026-12-23 it went to Feishu; Max now wants only what he asks there to be answered there (`AGENTS.md`).
- If the Mac mini was off at that moment, the message arrives when it is back, marked how late it is.
- A job can also be work rather than a fixed text ("每天 22:00 查明天北京的天气告诉我"). At that time it runs as a task in the conversation, as if Max had sent the instruction then, and its answer arrives as a message. He can reply to it, because it is part of the conversation.
- Asked, Dou says which jobs there are, when each runs next and what it last did. The macOS and iPhone apps show the same jobs as 事情 (Max, 2026-12-25, after the timetable by frequency was "只能一直向下滚"): 接下来, what comes next day by day, each to tick off, and Dou 在盯的, his own jobs, each with how it stood when he last looked.

## The schedule note

One note in `~/AI`, one job per list item, written so Max can read and edit it by hand:

```markdown
# 定时任务

时间都是北京时间。「发」原样发出这句话；「做」到点当成一条消息交给 Dou 去做。

- 每月 5 日 08:00 · 发「换视频会员」：该换视频会员了
- 每年农历八月十五 09:00 · 发「🥮 中秋」：今天中秋
- 每年 5 月第 2 个周日 09:00 · 发「💐 母亲节」：今天母亲节
- 每周三 23:00 · 发「浇花」：浇花
- 2026-12-01 08:10 · 发「交物业费」：交物业费
- 2027-06-27 前 90、60、30、14、7、3、1、0 天 09:00 · 发「续 doudou.website」：doudou.website 到期（NameCheap）
- 每天 22:00 · 做「🌤️ 明日天气」：查明天北京的天气，一句话告诉我
- （停）每天 23:00 · 发「读书」：该读书了
- 每 5 分钟，至 2026-12-26 · 看「🎬 复联放票」：scripts/movie-showtimes.ts 38685 2026-12-26
```

A job carries a short name in 「」 right after 发, 做 or 看 (Max, 2026-11-26: "按你建议来"). The apps and the conversation's "已加定时任务 · …" lines show it instead of the text; a job without one shows the first line of its text. A name may hold the placeholders the text may. It is not part of the job's identity, so naming or renaming a job keeps what it has fired; Dou names every job it adds. **An emoji at the start of the name says what kind of thing it is**: a `发` job without one is something for Max to do and has a circle to tick, one with an emoji is a day that is only marked (a birthday, an anniversary, a holiday), and a job of Dou's own shows it as its picture.

**Ticking** (Max said go on 2026-12-25). Ticking a one-off, a countdown or `起每天` without a last day ends it; ticking any other ticks this occurrence only. A ticked occurrence is not sent, and it can be taken back until the end of the day it was ticked; one whose time came meanwhile is then said at once, marked late as any other when that is more than a few minutes on. Each tick is of one occurrence and leaves every other alone. The tick is kept with what the job has fired, not in the note, and Dou remembers it as something Max did, without a line in the conversation.

The time forms, all in Asia/Shanghai: `每天 HH:MM`; `每周X[、X…] HH:MM`; `每月 D 日 HH:MM`; `每年 M 月 D 日 HH:MM`; `每年 M 月第 N 个周X HH:MM`; `每年农历<月><日> HH:MM` (leap months not matched); a single `YYYY-MM-DD HH:MM`; `YYYY-MM-DD 前 N、N… 天 HH:MM` (supports `{剩余天数}`); `YYYY-MM-DD 起每天[至 YYYY-MM-DD] HH:MM`; `YYYY-MM-DD 起每 N 天 HH:MM` (supports `{天数}`, elapsed Days Matter count); and `YYYY-MM-DD 起每年 HH:MM` (supports `{周年}`). `（停）` in front pauses a job. Anything else is not a job and is rejected (below).

**A job with no time left leaves the note** (Max, 2026-12-24, at a one-off job of five days before whose page said 不会再到: "这种定时任务不应该还留着"; 18 such lines had piled up). A single date once it has fired, a countdown or a range after its last day, a one-time job Max ticked, whatever its kind and also when paused; a `发` job first stays through the day it fired or was ticked, so the list still shows what today held. The program takes the line out and commits it ("Dou: end a finished job"), at the first check with no task at work, so a `做` job's line stays until its task has ended. Nothing is said, except for a job that never fired because its time was already past when Dou first read it. What it said stays in the conversation, and the line in the note's git history.

## Waiting for something to happen

「看」 is a job at a short interval that looks instead of speaking (Max, 2026-12-22: "其实本质是间隔比较短的定时任务呢", to a design that had made watching an ability of its own with a name and a page). Until then this note left intervals under a day out on purpose, and Dou met two requests, tickets going on sale and a hospital queue, with scripts it left running by hand: no app showed them, nothing could stop them, a restart ended them unsaid, and they wrote their alerts into the note as past-dated `发` lines.

- **Time**: `每 N 分钟` or `每 N 小时`, from 1 minute to 24 hours, and optionally `，至 YYYY-MM-DD` or `，至 YYYY-MM-DD HH:MM`. Only 看 repeats within a day: a 做 job every 5 minutes would be 288 model runs a day.
- **What it runs**: a script of the workspace (`.ts`, `.mjs` or `.js`) and its arguments, with the Core's own Node, for at most 60 s. Never a shell command: the note syncs from other devices, and a line in it must not run whatever it says. It needs a 「name」, since its text is no sentence to show.
- **What Max hears**: what the script prints, when it has a line that the last thing it told him did not. Something gone from a list is no news. No model is called. The script says how things stand now; what was already said is the program's to remember, across restarts and a changed interval or end.
- **When it ends**: a last line `DONE` from the script, or its last time passing, as for any job. An end that passes with nothing ever told is said once ("到期了，一直没等到").
- **When it cannot look**: the script exits with an error or runs out of time. The third failure in a row is said once, with the reason, and it goes on trying.

It looks as soon as Dou first sees it, and once after a time away. The apps list it with the other jobs; its page shows what it last told Max and what its latest looks came to.

Lunar dates come from a conversion table, not from Node's built-in Chinese calendar: on 2026-11-19 `Intl.DateTimeFormat("zh-CN-u-ca-chinese")` put the 2027 Lunar New Year on 7 February, while the Hong Kong Observatory's table and the 2027 public holidays put it on 6 February. The table is checked against the Observatory's published conversion for the years in use.

## Where it lives in the code

- **`schedule.ts`** (new, no I/O): parses the note into jobs and computes a job's occurrences between two instants. Each job's identity is its normalised line, so editing a line makes it a new job.
- **Workspace**: after a `write` or `edit` touches the schedule note, it parses the result; if any list item is not a valid job, the change is refused and the tool returns which line and why, so the model fixes it in the same task. A job that silently never fires is the failure this prevents.
- **Service**: owns the clock, when its Feishu entrance is on (from when jobs were sent there; it still keeps a second Dou from firing them). Once a minute, after the usual pull, it reads the note, and for each job sends the occurrences due since its last check.
  - `发` is said in the conversation by the program, with no model call, and pushed to the iPhone; the text is in the history, so a reply like "推迟一天" has its context.
  - `做` becomes a task in the conversation (`agent.send` with origin `schedule:<job>@<time>`), following every existing task rule: it moves to the background when Max sends a message, waits behind a message of his queued with it, one commit if it changed notes, never rerun after a change. Its answer is pushed to the iPhone. If a silent-monitor `做` job has nothing to alert and replies `NO_ALERT`, Dou shows and pushes nothing and omits it from chat history (while keeping the full run in trace). The words in brackets beside it, `NO_ALERT（还没公布）`, are how things stand, which the apps show under the job's name. What such a job asks or tells Max on the way stays, as a notice.
  - `看` runs its script beside the clock, never two looks of one job at once, and stops it when Dou stops.
- **Dou's own jobs** (`consolidation.ts`): beside the note's jobs the service runs two of its own ([architecture](architecture.md), "Memory and recovery"). `每天 03:00 · 做「每晚整理」` (2026-12-17) is a silent-monitor `做` job that consolidates the conversation into the notes. `每天 03:30 · 做「每晚回看」` (2026-12-25) looks back at how yesterday's work was done and becomes a task for each kind of thing worth it, none on most quiet days. They are not lines in the note, because a folder that starts empty has no schedule note to carry them, and the apps do not list them.
- The service saves the occurrence, its message and the unread count together, so a repeated check after a crash adds nothing. A push that cannot connect is tried again for an hour, not across a restart: the message is then in the apps and in the number on their icons. [Compared with other products](competitors.md#remind-me-even-if-im-away)

## Missed occurrences

The schedule calculates the next date from the rule itself. A fifth weekday can be many years away. A leap-day anniversary skips years without February 29. Reminder details include the year when the next occurrence falls outside the current Beijing calendar year.

With Feishu connected, the Core records a new reminder as soon as it reads the schedule containing it. A reminder added between clock checks can therefore fire at the next check or survive a restart across its first deadline. An entry already overdue when Dou first reads it starts from that observation.

On start, each job contributes only its latest missed occurrence: a reminder missed for three days, or a one-off date that passed while Dou was off, fires once. One late reminder carries a delay such as “（晚了 3 小时）”; several late fixed reminders arrive together in due-time order, and reminders said separately from one check stand in that order. Scheduled work still runs as a task.

The clock records an occurrence together with the task or reminder that represents it, so a crash while preparing another job leaves unfinished reminders due. Pausing and resuming a job skips the paused interval, even when both happen between clock checks; resuming an active job again keeps its due time.

## Moving off Hermes

1. The 16 plain reminders become `发` lines. Each Hermes job is paused in the same step its line lands (pausing Hermes's jobs needs Max's yes; nothing on Hermes is deleted).
2. For a week, the apps and the trace show each job's firings; a miss is compared against what Hermes would have sent.
3. The five jobs that need data from the web (weather, GitHub Trending, F1 tickets, gold price, doorbell battery) waited for the tools discussion (agenda item 3); Dou has since gained web search and controlled local commands, so they can be `做` jobs.
4. The four home-appliance jobs go to Home Assistant automations or `home-bot`, not to Dou.
5. Once nothing on Hermes is on, its container stops (Max's yes) and its data is archived for 90 days.

## Acceptance

[Verification](verification.md) V14, V26 and V27; also, the lunar dates of the nine Hermes birthdays for 2027 and 2028 match the Hong Kong Observatory's table.

## Decided by Max (2026-11-19)

1. The note is `~/AI/定时任务.md` at the root, listed in the root `INDEX.md`.
2. Catch-up: only the latest missed occurrence of each job, marked late.
3. Each Hermes job is paused as its line lands, rather than running both for a week and getting two messages.
