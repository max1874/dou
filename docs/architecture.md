# Dou architecture

Dou is a personal AI agent. One agent works in the conversation, thinking and calling tools the way a coding agent does; a piece of work that runs long moves to the background so the conversation is free again.

There is one Dou per person, ever (Max, 2026-11-19, `AGENTS.md`). Max's runs on the Mac mini, which is always on: one service, one conversation, one set of tasks and schedules, and the only writer of its clone of `~/AI`. Entrances reach that service and own nothing: the terminal and, next, the macOS app on the Mac mini over its local socket, and Feishu inside the service. Nothing of Dou runs on Max's Mac for now. The clone pulls before each task and pushes after each commit, because Max and his other agents edit `~/AI` elsewhere; that is git between people and tools, not between Dous.

```mermaid
flowchart LR
    Terminal["Terminal · dou"] -->|Messages, /bg, Ctrl+C| Service["Background service"]
    Service -->|Reply, tool steps, background results| Terminal
    Feishu["Feishu private chat"] -->|Long connection| Service
    Service -->|One reply per message| Feishu
    Service --> Agent["Agent · conversation and queue"]
    Agent -->|Each message is a task: agent loop| Model["Model provider"]
    Agent -->|read find grep cite write edit| Workspace["Workspace · notes, indexes, git"]
    Workspace <-->|Pull before a task, push after a commit| Remote["Git remote · edits made elsewhere"]
    Agent --> State["Local state · history and tasks"]
    Agent --> Trace["Trace · every model and tool call"]
    Host["Swift host"] -->|Supervises| Service
```

## Current ownership

| Boundary | Owns | Source |
| --- | --- | --- |
| Terminal and local connection | Input and display, connect or start, local socket framing | [`client.ts`](../src/client.ts), [`local.ts`](../src/local.ts) |
| Background service | Builds the runtime, handles the commands of every entrance, renders replies, results and traces, and sends each Feishu task's answer until Feishu has taken it | [`service.ts`](../src/service.ts) |
| App interface | HTTP and Server-Sent Events for the apps when `DOU_HTTP` is set, and the same routes through the relay: the conversation as items, messages, stop and background, the schedule, a cited note; a bearer token in `<state>/app.json` ([apps](apps.md)) | [`apps.ts`](../src/apps.ts) |
| Relay | When `DOU_RELAY` is set, connects out to the relay, proves Dou's ID, and serves each phone there over an end-to-end encrypted channel with the same routes as HTTP; keeps its keys in `<state>/relay.json` and the pairing link in `app.json` ([relay](relay.md)). The relay server itself is [`relay/`](../relay), on the Lightsail machine. | [`relay.ts`](../src/relay.ts), [`relay/`](../relay) |
| Schedule | Reads the schedule note's jobs and computes when each is due, in Beijing time, with lunar dates from the Hong Kong Observatory's tables; no I/O | [`schedule.ts`](../src/schedule.ts) |
| Feishu | The bot's long connection, the allowlist of users, dropping repeated deliveries, replies with an idempotency key, the program's cut of an over-long reply | [`feishu.ts`](../src/feishu.ts) |
| Agent | The conversation: its queue, the task in it, background tasks, the agent loop, history, the restart rule | [`agent.ts`](../src/agent.ts) |
| Model and workspace | Model sends and parses provider requests, reports token usage, and resends one that failed temporarily before any reply arrived. Workspace owns every file operation the agent can ask for: read, find, grep, cite, write and edit on eligible notes, each path-checked; it supplies the two root files as context, locates cited quotations, commits a task's changes to the workspace's git repository and pushes them, and pulls before each task. | [`model.ts`](../src/model.ts), [`workspace.ts`](../src/workspace.ts) |
| State and trace | State opens and atomically saves the workspace state file; trace appends every model call and tool call to a private file per day, kept 14 days. The service is the writer; clients never access either. | [`state.ts`](../src/state.ts), [`trace.ts`](../src/trace.ts) |
| Host and install | macOS process lifetime and restart; on a machine set up with `install-macos --autostart`, starting at login. A machine-local launcher supplies credentials to the host. | [`host/`](../host), [`bin/`](../bin) |

Every message becomes a task with a number. The task runs in the conversation: the model gets the workspace's root `AGENTS.md` and `INDEX.md`, the conversation history and the message, and calls tools until it answers in plain text, within 24 steps and 10 minutes. Its text and one line per tool step stream to the terminal. Nobody predicts how long a task will take: if it is still running after 30 seconds, or the user types `/bg`, the program moves it to the background, where the same loop continues with the context it has built, and the next message starts. At most two tasks run in the background; when both slots are taken a task stays in the conversation. Messages sent while a task is in the conversation are saved with their numbers and wait in order; `/stop` cancels one. Ctrl+C stops the task in the conversation, named by number so a late keypress cannot stop the next one. When the background is full at the threshold, the task moves as soon as a slot frees. (Decided with Max on 2026-11-18, replacing a router that could only delegate; the 30 seconds is a first guess to tune from traces.)

The conversation history holds each task's message and outcome in the order tasks end, failed and stopped ones included, so a background result is part of what the next message sees; tasks still running are listed for the model as data. An accepted message and its number are saved before the client sees acceptance, and closing a client does not cancel it; an ended task the user has not seen is shown on the next connection. After a crash, waiting messages keep their place, and an unfinished task that changed nothing replays its message in the background under the same number; this is not a checkpoint of the model's execution. A task records each note it sets out to change in the state file before changing it, and a task with such a record is never rerun: it is reported unfinished with the notes it touched. Every task that changed notes commits exactly those notes when it ends, as one commit carrying the user's message, its subject marked `(stopped)` or `(unfinished)` when it did not finish, so each task is one revertible step and no later task's commit sweeps in another's change. `write` only creates a note and `edit` replaces one exact passage of the note as it is at that moment, so a partial or stale read cannot overwrite a file; changes and commits run one at a time; `AGENTS.md` and `CLAUDE.md` cannot be changed by the agent, because they instruct agents that can run commands (Max wants a confirmation step here instead, not yet designed). Saved chat and tasks belong to a workspace. The Markdown notes remain the source of truth; the state file is for conversations and execution, not a second knowledge base.

The Feishu entrance takes only text messages in a one-to-one chat from the users in `DOU_FEISHU_USERS`. It marks a message it took with a reaction and answers each task with one reply holding the whole answer, its source lines and its changes; tool steps are not sent. The commands are the terminal's, typed as text, with `/stop N` in place of Ctrl+C. A message Feishu delivers twice becomes one task: the transport drops repeats it has seen, and a task records the message it answers, so a redelivery after a restart is dropped too. An answer Feishu has not taken is sent again every minute and after a restart, under a key derived from the message, so it arrives once. Feishu's conversation is separate from the terminal's (Max, 2026-11-19: "分开吧先"); both read and write the same notes.

Scheduled jobs live in `定时任务.md` at the workspace root, one top-level list item per job ([design](schedule.md)). The workspace refuses a change to that note with a line the program cannot read, and returns each job's next time to the model. Only a Dou whose Feishu entrance is on fires jobs, once a minute after a pull: `发` puts its text in a saved outbox, sent to Feishu until taken, and into the conversation history; `做` becomes a task in the conversation whose answer is sent as its own message. Each job keeps when it was last checked, so a new job starts from now and a gap fires only the latest missed time, marked late; keys made from the job and the time keep a repeated check from sending twice.

The notes are shared through git. Before each task the workspace pulls with fast-forward only, so a machine with local commits or a local change in the way simply waits; after each commit it pushes, and when the remote has moved it rebases once and pushes again. A rebase that stops on a conflict is undone and the commit stays local; the reply says it was not pushed. A pull that failed shows in `/trace`.

The trace records, per task: the full first request (system prompt, history, message), each model reply with its duration and token usage, each tool call with its arguments, duration and full result or error, the move to the background, and the end. `/trace` renders one line per step, timed from the task's start. It holds the user's notes and conversation, so it stays in the private state directory and is never sent anywhere.

## Where new work goes

- **Another entrance:** use the service's `command` and task events, as Feishu does. A new adapter must not run its own agent, write task state, or infer task state from terminal output. Define conversation identity and where results go before adding it.
- **Another capability:** add it as a tool with explicit inputs and permissions, at the boundary that owns what it touches (the workspace for notes). An operation with side effects needs a replay rule and an authorization boundary before it may run after a restart. Replaying a task that changed nothing is not a precedent for repeating writes. Workspace writes follow the rule above (intent saved first, never rerun, one commit per finished task), and their authorization is settled: the model judges when to show a change first, and the workspace's git history is the undo. A capability that reaches outside the workspace (a command, a network call, a message) needs its own rule.
- **Another source of knowledge:** put loading and source metadata at the workspace boundary. A rendered citation comes from the actual read: the agent supplies a quotation and the workspace finds its line, so the model never supplies a line number.
- **Another model or host:** keep provider and launch details outside conversation and task policy. The repo accepts injected credentials; personal credential names and scripts stay outside it.

Keep the current layout until a new capability needs a boundary we cannot express with it. When splitting a module, update this map and the dependency check together. [Verification](verification.md) defines what is required to ship a change.
