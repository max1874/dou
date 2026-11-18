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
| Model and workspace | Model sends and parses provider requests, and resends one that failed temporarily before any reply arrived. Workspace reads eligible files, supplies the two root files as context, returns source material and locates cited quotations. | [`model.ts`](../src/model.ts), [`workspace.ts`](../src/workspace.ts) |
| State | Opens and atomically saves the workspace state file. The service is the writer; clients never access it directly. | [`state.ts`](../src/state.ts) |
| Host and install | macOS process lifetime and restart. A machine-local launcher may supply credentials to the host. | [`mac/`](../mac), [`bin/`](../bin) |

The router can delegate a lookup; only workers have note tools. On every turn the workspace gives the router the root `AGENTS.md` and `INDEX.md`, so it knows the user and what the workspace holds, and the router may quote those two files through the same citation check. It sees every task since the conversation began, the two latest finished ones in full and the others as short entries it can read by number. A worker receives the user's message verbatim next to the router's brief. An accepted task and its ID are saved before the client sees acceptance. Closing a client does not cancel it. After a crash, unfinished lookups replay their read-only brief under the same ID; this is not a checkpoint of the model's execution. Saved chat and tasks belong to a workspace. The Markdown notes remain the source of truth; the state file is for conversations and execution, not a second knowledge base.

## Where new work goes

- **Another entrance:** use service operations and task events. Split those operations out of socket handling when a second client needs them. A new adapter must not run its own router, write task state, or infer task state from terminal output. Define conversation identity and where results go before adding a second channel.
- **Another capability:** add it at the worker boundary with explicit inputs and permissions. Start with the existing task manager. An operation with side effects needs a replay rule and an authorization boundary before it may run after a restart. Read-only lookup replay is not a precedent for repeating writes. For writes to the workspace the authorization side is settled (the model judges when to show a change first; the workspace's git history is the undo); the replay shape to use is in [What Dou takes from the Super-agent design](super-agent.md).
- **Another source of knowledge:** put loading and source metadata at the workspace boundary. A rendered citation comes from the actual read: the worker supplies a quotation and the workspace finds its line, so the model never supplies a line number.
- **Another model or host:** keep provider and launch details outside conversation and task policy. The repo accepts injected credentials; personal credential names and scripts stay outside it.

Keep the current layout until a new capability needs a boundary we cannot express with it. When splitting a module, update this map and the dependency check together. [Verification](verification.md) defines what is required to ship a change.
