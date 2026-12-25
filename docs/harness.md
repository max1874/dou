# Harness architecture (`dou-sdk` and peer SDKs)

Recorded 2026-11-21 (Max: "把我们自己这套变成 `dou-sdk`，这样就优雅多了，和后面我们要接的 sdk 平级").

## Why split Dou Core from execution harnesses

Wrapping external CLIs (`lark-cli`, `gh`, `asc`, mail, calendar) one by one as hand-written TypeScript tools does not scale, and hardcoding Dou's own DeepSeek loop inside `src/agent.ts` would make other harnesses second-class bolt-ons. So Dou has two layers:

```mermaid
flowchart TB
    Entrances["Entrances · Mac / iPhone / Android apps (LAN or relay) · Feishu"] --> Core
    Core["Dou Core\nOne conversation · Memory & recall · ~/AI git & undo\nnew message → background · per-note write locks · Schedule · Trace"]
    Core -->|"Harness protocol (run, streaming callbacks)"| DouSDK["packages/dou-sdk\nDou's own loop · DeepSeek · fs tools · skills · exec"]
    Core -->|"Same protocol"| ClaudeSDK["packages/claude-sdk\nthe claude CLI, stream-json"]
    Core -->|"Same protocol"| CodexSDK["packages/codex-sdk\nthe codex CLI, exec --json"]
```

### What stays in Dou Core

Whichever harness runs a turn, these never move into an SDK:

1. **One person, one Dou**: one conversation across every entrance, with `memory/` and `~/AI` as the only durable memory. An SDK may keep ephemeral caches; Dou owns canonical history and injects context into every turn, so switching harnesses never splits Max's context.
2. **Lifecycle and attention**: moving a task to the background when a new message arrives, background slots, per-note write locks, crash recovery and scheduled jobs (`定时任务.md`).
3. **Verified citations and git commits**: `cite` line verification, `recall`, `stop`, `ask`, and one commit per task with undo, offered to every harness through the same bridge.

## Connection to DeepSeek Super-agent

This is the half [`super-agent.md`](super-agent.md) deferred on 2026-11-18: the resident Dou stays close to `~/AI`, its memory and Max's attention, and runs everyday requests on the default harness without a router; long, CLI-heavy or coding work can go to an isolated worker on another harness (`dou-tool delegate`), streaming its steps into the task while Dou stays the single voice.

Safety boundaries, settled 2026-11-21:

- **No per-command approval popups.** Max rejected them ("99% 的审批都会被默认 yes"). An approval callback in the contract was never wired to anything and was removed on 2026-12-09.
- **Three structural layers instead:** (1) hard-blocked destructive and credential-reading commands in `exec.ts`, and a child environment stripped of secrets; (2) reversible, everyday actions run without asking and show as steps, with one commit per task and undo for `~/AI`, and `onSideEffect` recorded before a command runs so a crashed task is never replayed blindly; (3) for outward actions that cannot be undone (messages and email to other people, deleting remote data), draft-first defaults and one-time capability switches, as the mail plugin does ([plugins](plugins.md)).
- **`observe` mode**: proactive, event-driven triggers start by only recording what they would do ([super-agent](super-agent.md)).

## The symmetric Harness contract (`src/harness.ts`, `src/bridge.ts`, `bin/dou-tool`)

`src/agent.ts` depends only on `src/harness.ts` and `src/bridge.ts`; `scripts/lint-architecture.mjs` stops it importing any concrete SDK, and stops the SDK packages importing `src/`.

The Core never passes JS tool callbacks into a harness. Every SDK owns its own file, search, shell and skill tools, and reaches the Core's capabilities through one CLI over a private Unix socket. No MCP and no hooks are involved:

- `src/bridge.ts` listens on `<state>/bridge.sock` (mode `0600`) and mints a per-task token, injected through `request.env` with the socket path and `PATH` (`DOU_BRIDGE_SOCK`, `DOU_TASK_TOKEN`). `BU_NAME` goes with them, so the `open-browser-use` skill gives each task its own tabs.
- `bin/dou-tool` works the same inside every SDK: `cite`, `recall`, `digest`, `review`, `stop`, `ask`, `answer`, `schedule`, `keep`, `delegate`, and `dou-tool <plugin> <action>` for plugin actions. The Core handles them all in `agent.ts`.
- After any SDK finishes a turn, the Core reconciles the workspace (`workspace.reconcile()`): `dou-sdk` reports its named writes and brackets each shell command so the workspace sees which files it changed; a harness without that falls back to a turn-wide Git comparison. The workspace reverts an edit to `AGENTS.md` / `CLAUDE.md` or an unreadable `定时任务.md`, computes schedule events, and commits the changed notes as one revertible commit.

A `Harness` has:

- `id` (`"dou-sdk"`, `"claude-sdk"`, `"codex-sdk"`) and `name`, the model label shown to clients (e.g. `"deepseek-flash"`).
- `capabilities?: { exec, skills, reportsWorkspaceWrites? }`; the Core reads only `reportsWorkspaceWrites`.
- `run(signal, request, callbacks) → Promise<{ text, links }>`, which runs one turn to completion or throws.
- `ask?(signal, system, question) → Promise<{ text, usage }>`, optional: one question to the model without tools or conversation. The Core asks it, after a reply is out, whether the task got the user what he asked for (`outcome` on the task and in the trace: 办成, 没办成 or 不确定); a harness without it leaves its tasks unjudged and has no nightly look back. It judges the reply, not whether Feishu has delivered it.
  - `request`: `system`, `history` (canonical turns with text and images), `prompt`, `cwd`, `env`, and `confined?` (the only commands this turn may run, and no web; only `dou-sdk` does it, and only a harness with `ask` gets such a turn from the Core).
  - `callbacks`: `onStart`, `onStepStart`, `onText`, `onStep`, `onWaiting`, `onLink`, `onModel`, `onTool`, `beforeCommand`, `beforeFileWrite` (the per-note write lock) and `onSideEffect`.

`HarnessRegistry` holds the harnesses. `src/service.ts` registers all three at start, `dou-sdk` first; `DOU_HARNESS` (`dou-sdk` by default) chooses which one runs the conversation, and any of them can be named in `dou-tool delegate --harness <id>`. The Mac app passes no `DOU_HARNESS`, so only a launcher env file can set it.

The `claude` and `codex` CLIs announce a file they are about to write but cannot be refused it, so `claude-sdk` and `codex-sdk` ignore `beforeFileWrite`. For a delegated worker the Core takes the note's write lock when the write is announced; if another task holds it, the worker is stopped and `dou-tool delegate` fails with the reason. The CLI does not wait for the Core, so a write that lands first stays in the file and goes into the other task's commit; the failure says so. An announced write claims nothing for the task's commit, since it may still fail: what the worker changed is what became dirty while the delegating command ran.

Known gaps: `dsh-sdk` announces no writes, and what any worker writes through a shell command is not announced either, so neither takes the lock; nor does `claude-sdk` or `codex-sdk` when `DOU_HARNESS` makes it run the conversation; and both SDKs start their CLIs without disabling the user's own MCP servers, which those CLIs may load (inferred from the arguments, not observed).

## `packages/dou-sdk`

`packages/dou-sdk` (`@dou/sdk`) is a self-contained, general-purpose TypeScript Agent SDK with no imports from `src/`:

- `types.ts`: the SDK's own types, structurally compatible with `src/harness.ts`.
- `model.ts`: an OpenAI-compatible streaming client; retries 408, 429 and 5xx, waits for a connection that cannot open (`onWaiting`), and extracts DeepSeek's thinking and built-in web search (`searchStep`, `links`).
- `web.ts`: opens a public page from the primary itself, as a phone's browser, when DeepSeek's Fetch API cannot (`web_fetch`). It only reads (GET, no saved cookies or login), on the default web ports, and refuses private addresses on every redirect. Behind Surge, which answers every name with a stand-in address, it asks a public resolver (223.5.5.5) for the real one first. Xiaohongshu links are read this way first: the page's own data has the note, its first comments, and its pictures, which `loop.ts` hands to the model, up to nine at a time, in a message marked as the program's.
- `fs.ts`: workspace file tools (`read`, `locate`, `grep`, `write`, `edit`) confined to `request.cwd` with symlink and traversal checks, read-before-edit, and `protectedFiles`. `read` also shows the model a picture (jpeg, png, webp, up to 4 MB), from anywhere on the computer: a screenshot is saved outside the workspace, and only bytes that are a picture come back.
- `pictures.ts`: which bytes the model can see as a picture, for `web.ts` and `fs.ts`.
- `skills.ts`: `SKILL.md` discovery and a path-checked `skill` loader.
- `exec.ts`: controlled shell execution: process-group termination on timeout or abort, bounded head and tail output, a secret-stripped environment plus the task's own variables, and command classification (`readonly` / `mutating` / `blocked`). `DOU_EXEC` (`off` / `readonly` / `auto`) sets the policy; the benchmark runs `readonly`.
- `loop.ts`: the multi-step tool loop (`runLoop`), which records `onSideEffect` before a mutating command and bounds oversized tool output.
- `index.ts`: `DouSdk`, implementing the `Harness` contract, and `createDouSdk()`.

## History

Built in three steps on 2026-11-21: the contract and `dou-sdk` with `Agent` moved onto it (V15); skills and controlled `exec` (V16); `claude-sdk`, `codex-sdk`, `DOU_HARNESS`, `dou-tool delegate` and `digest`, and workspaces without `AGENTS.md` / `INDEX.md` (V17). See [Verification](verification.md).
