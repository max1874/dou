# Dou architecture

Dou is a personal AI agent. It keeps talking while separate tasks run, and gives the user a result they can check and come back to. The terminal is the current entrance; it does not own the work.

```mermaid
flowchart LR
    Terminal["Terminal · dou"] -->|Local commands| Service["Background service"]
    Service -->|Replies, progress, results| Terminal
    Service --> Router["Router · conversation"]
    Router -->|Task brief| Tasks["Task manager"]
    Tasks --> Worker["Worker · independent context"]
    Router & Worker --> Model["Model provider"]
    Worker --> Workspace["Workspace · notes and indexes"]
    Router & Tasks --> State["Local state · chat and task records"]
    Host["Swift host"] -->|Supervises| Service
```

## Current ownership

| Boundary | Owns | Source |
| --- | --- | --- |
| Terminal and local connection | Input and display, connect or start, local socket framing | [`client.ts`](../src/client.ts), [`local.ts`](../src/local.ts) |
| Background service | Builds the runtime, handles local commands, delivers task events | [`service.ts`](../src/service.ts) |
| Agent | Router owns conversation policy and delegation, and reads saved tasks. Task manager owns task lifecycle. Each worker has its own context and tool set. | [`agent.ts`](../src/agent.ts) |
| Model and workspace | Model sends and parses provider requests, and resends one that failed temporarily before any reply arrived. Workspace owns every file operation a worker can ask for: read, find, grep, cite, write and edit on eligible notes, each path-checked; it supplies the two root files as context, locates cited quotations, and commits a task's changes to the workspace's git repository. | [`model.ts`](../src/model.ts), [`workspace.ts`](../src/workspace.ts) |
| State | Opens and atomically saves the workspace state file. The service is the writer; clients never access it directly. | [`state.ts`](../src/state.ts) |
| Host and install | macOS process lifetime and restart. A machine-local launcher may supply credentials to the host. | [`mac/`](../mac), [`bin/`](../bin) |

The router can delegate a task; only workers have note tools. A worker is an agent loop: the model calls workspace tools until it answers in plain text, within a step and time limit. On every turn the workspace gives the router the root `AGENTS.md` and `INDEX.md`, so it knows the user and what the workspace holds, and the router may quote those two files through the same citation check. It sees every task since the conversation began, the two latest finished ones in full and the others as short entries it can read by number. A worker receives the user's message verbatim next to the router's brief. An accepted task and its ID are saved before the client sees acceptance. Closing a client does not cancel it. After a crash, an unfinished task that changed nothing replays its brief under the same ID; this is not a checkpoint of the model's execution. A task records each note it sets out to change in the state file before changing it, and a task with such a record is never rerun: it is reported unfinished with the notes it touched, left uncommitted for the user to judge. A task that finishes commits exactly the notes it changed, as one commit carrying the user's message, so each task is one revertible step. `write` only creates a note and `edit` replaces one exact passage of the note as it is at that moment, so a partial or stale read cannot overwrite a file; changes and commits run one at a time; `AGENTS.md` and `CLAUDE.md` cannot be changed by a worker, because they instruct agents that can run commands. Saved chat and tasks belong to a workspace. The Markdown notes remain the source of truth; the state file is for conversations and execution, not a second knowledge base.

## Where new work goes

- **Another entrance:** use service operations and task events. Split those operations out of socket handling when a second client needs them. A new adapter must not run its own router, write task state, or infer task state from terminal output. Define conversation identity and where results go before adding a second channel.
- **Another capability:** add it at the worker boundary with explicit inputs and permissions. Start with the existing task manager. An operation with side effects needs a replay rule and an authorization boundary before it may run after a restart. Replaying a task that changed nothing is not a precedent for repeating writes. Workspace writes follow the rule above (intent saved first, never rerun, one commit per finished task), and their authorization is settled: the model judges when to show a change first, and the workspace's git history is the undo. A capability that reaches outside the workspace (a command, a network call, a message) needs its own rule.
- **Another source of knowledge:** put loading and source metadata at the workspace boundary. A rendered citation comes from the actual read: the worker supplies a quotation and the workspace finds its line, so the model never supplies a line number.
- **Another model or host:** keep provider and launch details outside conversation and task policy. The repo accepts injected credentials; personal credential names and scripts stay outside it.

Keep the current layout until a new capability needs a boundary we cannot express with it. When splitting a module, update this map and the dependency check together. [Verification](verification.md) defines what is required to ship a change.
