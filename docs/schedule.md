# Scheduled tasks

The primary Mac runs the scheduled tasks agreed with Max on November 19.

## Why

Max wants to retire Hermes (Mac mini, Docker). Its chat is barely used (2 sessions in the last 14 days), but 26 scheduled jobs are on, and they are what keeps it alive. 24 of the 26 never call a model: each is a Python script with its data written into it (nine birthdays, six of them lunar, sit inside `birthday_reminder.py`), and none of that is in `~/AI`. That is the problem Dou exists to remove: an agent with its own memory that cannot be synced with `~/AI`. Max, 2026-11-19: "所以回来，我们需要给我们的 agent 加上定时任务的能力".

## What Max will see

- In Feishu or the terminal he says "每月 5 号提醒我换视频会员". Dou adds one line to the schedule note in `~/AI`, commits and pushes it like any other note change, and answers with the next time it will fire.
- At 08:00 on the 5th a Feishu message from Dou arrives: "该换视频会员了". The timetable records the occurrence once. Feishu can receive a second copy if its acknowledgement was lost and the retry comes more than an hour later.
- If the Mac mini was off at that moment, the message arrives when it is back, marked how late it is.
- A job can also be work rather than a fixed text ("每天 22:00 查明天北京的天气告诉我"). At that time it runs as a task in the Feishu conversation, as if Max had sent the instruction then, and its answer arrives as a message. He can reply to it, because it is part of the conversation.
- Asked, Dou says which jobs there are, when each runs next and what it last did. The macOS and iPhone apps show the same jobs as a timetable, grouped by how often each comes, and a job in its inspector or sheet (`DESIGN.md`).

## The schedule note

One note in `~/AI`, one job per list item, written so Max can read and edit it by hand:

```markdown
# 定时任务

时间都是北京时间。「发」原样发出这句话；「做」到点当成一条消息交给 Dou 去做。

- 每月 5 日 08:00 · 发：该换视频会员了
- 每年农历八月十五 09:00 · 发：今天中秋
- 每年 5 月第 2 个周日 09:00 · 发：今天母亲节
- 每周三 23:00 · 发：浇花
- 2026-12-01 08:10 · 发：交物业费
- 2027-06-27 前 90、60、30、14、7、3、1、0 天 09:00 · 发：doudou.website 到期（NameCheap）
- 每天 22:00 · 做「明日天气」：查明天北京的天气，一句话告诉我
- （停）每天 23:00 · 发：该读书了
```

A job may carry a short name in 「」 right after 发 or 做 (Max, 2026-11-26: "按你建议来"). The apps' timetable and the conversation's "已加定时任务 · …" lines show the name instead of the text, which for a 做 job is a long instruction. The name is optional and is not part of the job's identity, so naming or renaming a job keeps what it has fired; Dou names the 做 jobs it adds.

The time forms, all in Asia/Shanghai: `每天 HH:MM`; `每周X[、X…] HH:MM`; `每月 D 日 HH:MM`; `每年 M 月 D 日 HH:MM`; `每年 M 月第 N 个周X HH:MM`; `每年农历<月><日> HH:MM` (leap months not matched); a single `YYYY-MM-DD HH:MM`; `YYYY-MM-DD 前 N、N… 天 HH:MM` (supports `{剩余天数}`); `YYYY-MM-DD 起每天[至 YYYY-MM-DD] HH:MM`; `YYYY-MM-DD 起每 N 天 HH:MM` (supports `{天数}`, elapsed Days Matter count); and `YYYY-MM-DD 起每年 HH:MM` (supports `{周年}`). `（停）` in front pauses a job. Anything else is not a job and is rejected (below). Deliberately absent: intervals shorter than a day and anything that watches a value (humidity, prices every 5 minutes); those are monitors, not reminders, and the home ones move to Home Assistant or `home-bot`.

Lunar dates come from a conversion table, not from Node's built-in Chinese calendar: on 2026-11-19 `Intl.DateTimeFormat("zh-CN-u-ca-chinese")` put the 2027 Lunar New Year on 7 February, while the Hong Kong Observatory's table and the 2027 public holidays put it on 6 February. The table is checked against the Observatory's published conversion for the years in use.

## Where it lives in the code

- **`schedule.ts`** (new, no I/O): parses the note into jobs and computes a job's occurrences between two instants. Each job's identity is its normalised line, so editing a line makes it a new job.
- **Workspace**: after a `write` or `edit` touches the schedule note, it parses the result; if any list item is not a valid job, the change is refused and the tool returns which line and why, so the model fixes it in the same task. A job that silently never fires is the failure this prevents.
- **Service**: owns the clock, when its Feishu entrance is on (jobs are sent there). Once a minute, after the usual pull, it reads the note, and for each job sends the occurrences due since its last check.
  - `发` is sent to Max's Feishu chat by the program, with no model call; the text is also added to the Feishu conversation history so a reply like "推迟一天" has its context.
  - `做` becomes a task in the Feishu conversation (`agent.send` with origin `schedule:<job>@<time>`), following every existing task rule: background threshold, one commit if it changed notes, never rerun after a change. Its answer is sent as a new message rather than a reply. If a silent-monitor `做` job has nothing to alert and replies `NO_ALERT`, Dou skips sending to Feishu and omits it from chat history (while keeping the full run in trace).
- The service saves the occurrence and its outgoing message together. When it restarts with delivery still pending, it retries with the original UUID. Feishu documents one hour of duplicate protection for that UUID. If the first send succeeded and its acknowledgement was lost, a retry after that window can deliver a second copy. The app's history still contains one reminder. [Feishu send API](https://open.larkenterprise.com/document/uAjLw4CM/ukTMukTMukTM/reference/im-v1/message/create) · [Observed retry outcomes](scheduled-reminder-comparison.md#observed-outcomes)

## Missed occurrences

The timetable calculates the next date from the rule itself. A fifth weekday can be many years away. A leap-day anniversary skips years without February 29. Reminder details include the year when the next occurrence falls outside the current Beijing calendar year.

With Feishu connected, the Core records a new reminder as soon as it reads the schedule containing it. A reminder added between clock checks can therefore fire at the next check or survive a restart across its first deadline. An entry already overdue when Dou first reads it starts from that observation.

On start, each job contributes only its latest missed occurrence. A recurring reminder missed for three days contributes one occurrence. A one-off date that passed while Dou was off also fires once. One late reminder carries a delay such as “（晚了 3 小时）”. Multiple late fixed reminders arrive together, with their due times in order. Separately delivered reminders from the same check also go out in due-time order. Dou waits for each Feishu send to finish before starting the next notice. A temporary send failure keeps that notice for a later retry while allowing the others through. Scheduled work still runs as a task.

The clock records an occurrence alongside the task or outgoing reminder that represents it. A crash while preparing another job leaves unfinished reminders due. Pausing and resuming an existing job skips its paused interval, even when both changes happen between clock checks. A repeated resume of an active job leaves its original due time intact. A message already queued for delivery keeps its key through pauses, restarts and a later failure to read the schedule note.

## Moving off Hermes

1. The 16 plain reminders become `发` lines. Each Hermes job is paused in the same step its line lands (pausing Hermes's jobs needs Max's yes; nothing on Hermes is deleted).
2. For a week, the apps and the trace show each job's firings; a miss is compared against what Hermes would have sent.
3. The five jobs that need data from the web (weather, GitHub Trending, F1 tickets, gold price, doorbell battery) wait for the tools discussion (agenda item 3): Dou cannot reach the web yet.
4. The four home-appliance jobs go to Home Assistant automations or `home-bot`, not to Dou.
5. Once nothing on Hermes is on, its container stops (Max's yes) and its data is archived for 90 days.

## Acceptance

- Live on the Mac mini: Max asks in Feishu for a reminder two minutes out; the line lands in the note and on GitHub; the message arrives once at that minute.
- A restart of the host spanning a fire time: the message arrives once, marked late.
- An invalid line written by the model is refused with the line number, and the note on disk is unchanged.
- The lunar dates of the nine Hermes birthdays for 2027 and 2028 match the Hong Kong Observatory's table.
- A `做` job's answer arrives as a Feishu message and appears in the conversation history.

## Decided by Max (2026-11-19)

1. The note is `~/AI/定时任务.md` at the root, with a row in `~/AI/AGENTS.md`'s table pointing to it (Dou cannot edit that file; this session would add the row).
2. Catch-up: only the latest missed occurrence of each job, marked late.
3. Each Hermes job is paused as its line lands, rather than running both for a week and getting two messages.
