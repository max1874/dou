# What Dou takes from the Super-agent design

Dou's background tasks come from DeepSeek's article *Super-agent 设计探索* and its public prototype, [dsh-superagent-prototype](https://github.com/deepseek-ai/dsh-superagent-prototype). This page records what Dou adopted, what waits for a later capability, and what it leaves out, each with the reason, so a later session does not reopen these or copy the prototype wholesale. Read it with [Architecture](architecture.md) before adding a capability.

The full readings live in `~/AI`: the article in `2026/1109-DeepSeek-Super-agent-精读/notes.md`, and the prototype at commit `8c32a9d`, read file by file against Dou on 2026-11-18, in `2026/1118-dsh-superagent-读仓库/README.md`. That reading covered the documents, prompts and all of `src` except the web panel; the tests were not read and nothing was run.

## What the two sources are

The article argues that the limit on agent work has moved from model ability to human attention, so sessions should be something the system manages: one resident agent, driven by events, running many isolated workers, speaking with one voice. Its strongest evidence is that a model told to delegate still sometimes does the work itself, so the split has to be built into the structure.

The prototype is narrower than the article. It is a coding agent for one team on one GitHub repository, packaged as a plugin for DeepSeek's own harness, which supplies the agent loop, sessions, compaction and subagents. It has no long-term memory, no watchdog session, no separation of compute from devices, and nothing specific to a personal assistant; its README says parts of the article are not implemented. Its main session keeps a shell and a file reader and is told by prompt not to use them, which is the arrangement the article's own experiment argues against.

So Dou takes part of the article's design and a few of the prototype's mechanisms, not its domain model.

On 2026-11-18 Max decided that the hard split does not fit Dou. The split pays off when many people and events need the agent at once and jobs run for tens of minutes. Dou serves one person whose requests are mostly short, and the split cost more than it gave: the router could not see the notes, so it wrote a brief that drifted from what Max asked; results lived outside the conversation and needed a tool to read back; and a task could not ask Max anything. Dou now runs one agent in the conversation and keeps the article's other half: one resident core for every entrance, and work that outlives the window it was asked in. The program, not the model, moves a task to the background once it runs past a threshold. Revisit this if Dou starts running many long jobs at once or acting on events without being asked.

## Adopted

| From the sources | In Dou |
| --- | --- |
| One resident agent; work outlives the session that started it | [`agent.ts`](../src/agent.ts): one `Agent` per workspace in a background service. Closing the apps leaves tasks running; a long task moves to the background and the conversation goes on. |
| Whether to move work away is decided structurally, not by the model | The program moves a task once it runs past a threshold, or when a new message arrives; the model is never asked to predict. |
| The context window as a cache: put in what is likely to be needed, leave the rest outside with a way to fetch it | Every task carries the workspace's `AGENTS.md` and root `INDEX.md` and recent history; other notes are fetched with tools, and `read` pages long files by line range (`start_line`/`end_line`, including negative tail offsets). |
| A temporary provider or network failure is retried; any other failure is final | [`packages/dou-sdk/model.ts`](../packages/dou-sdk/model.ts) resends a request that got HTTP 408, 429, 5xx or no connection, before any reply has reached the caller. |
| Separate Dou's resident attention/memory core from pluggable execution harnesses (2026-11-21) | [`src/harness.ts`](../src/harness.ts) defines a peer `Harness` contract; Dou's own loop lives in [`packages/dou-sdk/`](../packages/dou-sdk) as an equal peer to future `claude-sdk` and `codex-sdk` ([harness](harness.md)). |
| The model submits something the program can check, and the program renders it | `cite`: the model gives a quotation and the workspace finds its line. The prototype uses the same idea for its accept decisions. |
| Every task keeps its ID across a restart | An unfinished task that changed nothing restarts from its message under the same number; waiting messages keep their place. |
| Store the intended effect before doing it, and never repeat it blindly after a restart (the prototype's effect queue, `src/app/effects.ts`) | A write or edit is recorded in the task before the file changes. A task with such a record is not rerun after a restart; Dou reports it unfinished with the notes it touched and commits them marked unfinished. Simpler than the prototype's keyed queue because the only effect is a file in a git repository, where the diff shows what happened. |

## Waiting for a capability

These are the prototype's mechanisms to consider as each capability arrives.

- **Anything Dou does without being asked.** Start in a mode that only records what it would have done, and switch it on after Max has read the record. The prototype calls this `observe` and makes it the default. For new mail Max chose an explicit subscription: name the mailbox inside a channel, show new senders and subjects as notices in that channel's conversation (which Feishu also receives), and pause when asked. The primary Mac's mail plugin owns the subscription and the provider position.
- **The Feishu entrance.** Give each inbound message a fixed ID and drop repeats, so a redelivered message cannot start a second task. Keep a receipt per outbound result with pending, sent and gone states, and send with the receipt's ID as Feishu's idempotency key. Have the program refuse an over-long chat message instead of letting the model split it. Check the bot identity at startup and disable the entrance on bad configuration instead of running half-configured.
- **A background task that needs Max.** End it through a structured result with a state and at most one concrete question, instead of inferring "waiting for a person" from prose. On 2026-11-30 Max approved the first case, a mail draft that can be confirmed or cancelled from a different entrance. The mail plugin retains the proposal while conversation continues. Other kinds of external action still need their own authorization and recovery rules. [Mail](plugins.md)
- **Tone on a chat channel.** Confirm a request once and name what will be done, stay quiet while working, and before sending anything ask what Max can now do with it. This is prompt text in the prototype, and reads well.

## Left out

| Prototype mechanism | Why Dou does not need it |
| --- | --- |
| Tickets, mandates, policy versions, allowed lists, admission tables | They answer who in a team may make the agent work and on what authority. Dou serves one person. |
| The evaluation pipeline that decides whether a message is a request | Built for group chats where most messages are not for the agent. Everything Max sends Dou is addressed to it. |
| Thread subscriptions, following a pull request to its merge, handing a message back | GitHub team workflow. A Dou task is one request carried to its end. |
| Long-lived worker sessions with messages injected mid-run, background jobs, worker slots | They depend on DeepSeek's harness. Dou's own loop is one function, and a task that changed nothing is cheap to rerun from its message. |
| A router that only dispatches, and a worker's result passing through it before Max sees it | Decided against on 2026-11-18 (above). Dou's program renders the answer and its quoted lines itself, which keeps them exact. |
| A shell for workers, limited by command shims and prompt text | The prototype's own documents say this is not a security boundary. Dou's agent gets named tools with path checks. |
| Recovery by telling the model not to repeat finished actions | Dou requires a replay rule the program enforces. |
| SQLite, a management panel, an HTTP API, versioned prompt overrides | Operations for a team. Dou's state is a few turns and twenty tasks in one file, and its prompts are code. |

## What neither source answers

Long-term memory. The article names it as the main open problem, and the prototype delegates the resident session's history to its harness. For Dou the durable memory is `~/AI` itself: what Max settles has to be written there, which is the write-back capability above, not a second store inside Dou.
