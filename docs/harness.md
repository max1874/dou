# Harness architecture (`dou-sdk` and peer SDKs)

Recorded 2026-11-21 (Max: "把我们自己这套变成 `dou-sdk`，这样就优雅多了，和后面我们要接的 sdk 平级").

## Why split Dou Core from execution harnesses

Wrapping external CLIs (`lark-cli`, `gh`, `asc`, mail, calendar) one by one as hand-written TypeScript tools does not scale, and hardcoding Dou's own DeepSeek loop inside `src/agent.ts` makes future external harnesses (`claude-sdk`, `codex-sdk`) second-class bolt-ons.

Instead, Dou splits cleanly into two layers:

```mermaid
flowchart TB
    Entrances["Entrances · macOS / iOS / Android / Feishu / Terminal / Relay"] --> Core
    Core["Dou Core\nOne conversation · Memory & recall · ~/AI git & undo\n30s -> Background · Queue · Schedule · Approval · Trace"]
    Core -->|"Harness protocol\n(run / abort / text / step / link / approval / result)"| DouSDK["packages/dou-sdk\nLightweight native loop · DeepSeek · future exec + Skills"]
    Core -->|"Same protocol"| ClaudeSDK["claude-sdk (planned)\nAnthropic Agent SDK"]
    Core -->|"Same protocol"| CodexSDK["codex-sdk (planned)\nOpenAI Codex SDK"]
```

### What stays in Dou Core forever
No matter which harness executes a turn or background worker, these invariants never move into an SDK:

1. **One person, one Dou**: one unified conversation across every entrance, with `memory/` and `~/AI` as the sole durable memory.
2. **Memory sovereignty**: third-party SDKs may keep ephemeral caches, but Dou owns canonical history and injects context into every turn. Switching harnesses never splits Max's context or creates a second Dou.
3. **Lifecycle and attention**: 30s auto-backgrounding, turning immediately to a new message, background slots, crash recovery, and scheduled jobs (`定时任务.md`) live in Dou Core.
4. **Verified citations and git commits**: `cite` line verification, `recall`, `stop` (background task control), and one-task-one-commit with undo stay owned by Dou Core and are exposed downwards to any harness (in-process for `dou-sdk`, local MCP for external SDKs).

## Connection to DeepSeek Super-agent

This completes the second half deferred in [`super-agent.md`](super-agent.md) on 2026-11-18:

- **Resident Dou** stays close to `~/AI`, full memory, and Max's attention. Short everyday requests run directly on the default harness (`dou-sdk`) without router drift.
- **Peer harnesses as isolated workers**: long, multi-step, CLI-heavy, or coding workloads can run in isolated background workers powered by `dou-sdk`, `claude-sdk`, or `codex-sdk`, streaming unified `step` events back to all clients while Dou remains the single voice talking to Max.
- **Structured safety boundaries** (enabled when `exec` / external writes arrive):
  - **Approval**: a harness requests structured user confirmation (`onApproval`) before external side effects (sending messages, editing calendars, mutating external repos).
  - **Effect accounting**: any task that executed an external side effect is recorded before execution and never blindly replayed after a crash.
  - **`observe` mode**: future proactive/event-driven triggers start record-only before turning on autonomous actions.

## The Harness contract (`src/harness.ts`)

`src/agent.ts` depends **only** on `src/harness.ts` and is statically prevented by `scripts/lint-architecture.mjs` from importing any concrete SDK (`packages/dou-sdk`, `claude-sdk`, `codex-sdk`).

A `Harness` implements:

- `readonly id: string` — stable identifier (`"dou-sdk"`, `"claude-sdk"`, `"codex-sdk"`).
- `readonly name: string` — runtime/model label shown to clients (e.g. `"deepseek-flash"`).
- `run(signal, request, callbacks) -> Promise<HarnessResult>` — runs one turn to completion:
  - **Input (`HarnessRequest`)**: `system`, `history` (canonical turns with text/images), `prompt` (text/images), `tools` (Dou-owned tools), `execute` (tool dispatcher owned by Dou Core), `maxSteps`.
  - **Callbacks (`HarnessCallbacks`)**: `onStart`, `onStepStart`, `onText`, `onStep`, `onLink`, `onModel`, `onTool`, and reserved `onApproval`.
  - **Output (`HarnessResult`)**: `{ text, links }` (or throws on failure/abort/timeout).

`HarnessRegistry` in `src/harness.ts` holds all registered peer harnesses and a default harness ID, wired at startup in `src/service.ts`.

## `packages/dou-sdk`

`packages/dou-sdk` (`@dou/sdk`) is a self-contained TypeScript package with **zero imports from `src/`**:

- `model.ts` — OpenAI-compatible SSE client, retries on 408/429/5xx/network errors, DeepSeek thinking + built-in web search extraction (`searchStep`, `links`).
- `loop.ts` — generic multi-step tool loop (`runLoop`) emitting streaming text, search steps, tool calls, and trace metrics.
- `index.ts` — `DouSdk` class implementing the `Harness` contract, plus `createDouSdk()` factory.

## Rollout phases

1. **Phase 1 (this change)**: Extract `src/harness.ts` + `packages/dou-sdk/`, move `Agent` onto the `Harness` contract, enforce zero SDK leakage in `scripts/lint-architecture.mjs`, and verify with V15.
2. **Phase 2**: Add controlled `exec` + `SKILL.md` discovery + structured `onApproval` / side-effect accounting in `packages/dou-sdk/` and Dou Core; accept with `lark-cli` end-to-end.
3. **Phase 3**: Register `claude-sdk` and `codex-sdk` as peer harnesses (exposing Dou's `recall` / `cite` / `stop` / `~/AI` tools over local MCP), supporting both switching the active harness and dispatching isolated background workers.
