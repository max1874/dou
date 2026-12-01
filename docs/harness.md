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
- **Structured safety boundaries (settled 2026-11-21):**
  - **No generic per-command approval popups:** Max rejected generic write-command popups ("99% 的审批都会被默认 yes" — approval fatigue / security theater).
  - **Three structural layers instead:** (1) hard-blocked destructive & credential-exfiltration patterns in `exec.ts` plus stripped child env; (2) reversible & everyday actions run silently with transparent timeline steps, one-task git commit + undo for `~/AI`, and pre-execution `onSideEffect` accounting so crashed tasks never blindly replay; (3) for future productized users, irreversible outward actions (sending messages/emails to others, deleting remote data) are controlled by **one-time capability switches and draft-first defaults** (not repetitive per-command popups). `onApproval` stays reserved only for rare explicit gates if ever needed.
  - **`observe` mode**: future proactive/event-driven triggers start record-only before turning on autonomous actions.

## The symmetric Harness contract (`src/harness.ts` + `src/bridge.ts` + `bin/dou-tool`)

`src/agent.ts` depends **only** on `src/harness.ts` (and `src/bridge.ts`), and is statically prevented by `scripts/lint-architecture.mjs` from importing any concrete SDK (`packages/dou-sdk`, `claude-sdk`, `codex-sdk`).

**Zero in-process privilege (2026-11-21):** Dou Core never passes JS tool callbacks into a harness. Instead, every SDK owns its own general-purpose file/search/shell/skill tools and talks back to Dou Core's product capabilities (`cite`, `recall`, `stop`, `schedule`) through the **exact same CLI + private Unix socket bridge**:

- `src/bridge.ts` listens on `<state>/bridge.sock` (mode `0600`) and mints an ephemeral per-task token injected via `request.env` (`DOU_BRIDGE_SOCK`, `DOU_TASK_TOKEN`, `PATH`).
- `bin/dou-tool` (`cite`, `recall`, `stop`, `schedule`) works identically inside `dou-sdk`, `claude-sdk`, and `codex-sdk` — zero MCP, zero hooks, zero asymmetry.
- Post-turn workspace reconciliation (`workspace.reconcile()`) runs in Dou Core after **any** SDK finishes: the built-in SDK reports named writes and lets the workspace observe which files became dirty during a shell command. An external harness without those notifications uses the turn-wide Git comparison. The workspace reverts any unauthorized edit to `AGENTS.md` / `CLAUDE.md` or unreadable `定时任务.md`, computes schedule events, and commits changed notes as one revertible commit.

A `Harness` implements:

- `readonly id: string` — stable identifier (`"dou-sdk"`, `"claude-sdk"`, `"codex-sdk"`).
- `readonly name: string` — runtime/model label shown to clients (e.g. `"deepseek-flash"`).
- `readonly capabilities?: { exec: boolean; skills: boolean }`
- `run(signal, request, callbacks) -> Promise<HarnessResult>` — runs one turn to completion:
  - **Input (`HarnessRequest`)**: `system`, `history` (canonical turns with text/images), `prompt` (text/images), `cwd`, `env` (task-scoped bridge env).
  - **Callbacks (`HarnessCallbacks`)**: `onStart`, `onStepStart`, `onText`, `onStep`, `onLink`, `onModel`, `onTool`, `onSideEffect`, and reserved `onApproval`.
  - **Output (`HarnessResult`)**: `{ text, links }` (or throws on failure/abort/timeout).

`HarnessRegistry` in `src/harness.ts` holds all registered peer harnesses and a default harness ID, wired at startup in `src/service.ts`.

## `packages/dou-sdk`

`packages/dou-sdk` (`@dou/sdk`) is a self-contained, general-purpose TypeScript Agent SDK with **zero imports from `src/`**:

- `types.ts` — SDK-owned types (`Tool`, `Message`, `SkillMeta`, `ExecMode`, `ExecResult`, `SideEffect`, `ApprovalRequest`, `HarnessCapabilities`), structurally compatible with `src/harness.ts`.
- `model.ts` — OpenAI-compatible SSE client, retries on 408/429/5xx, waits for a connection that cannot open (`onWaiting`), DeepSeek thinking + built-in web search extraction (`searchStep`, `links`).
- `fs.ts` — general-purpose workspace file tools (`read`, `locate`, `grep`, `write`, `edit`) scoped strictly inside `request.cwd` with symlink/traversal checks, read-before-edit safety, and optional `protectedFiles`.
- `skills.ts` — `SKILL.md` frontmatter discovery (`discoverSkills`), prompt index formatting (`formatSkillsPrompt`), and path-checked `skill` loader (`loadSkillFile`) supporting symlinks and nested reference files.
- `exec.ts` — controlled CLI/shell execution (`runExec`) with detached process-group termination on timeout/abort, bounded head+tail stdout/stderr capture, credential-stripped child environments merged with explicit task-scoped `extraEnv` (`sanitizedEnv`), command classification (`classifyCommand`: `readonly` / `mutating` / `blocked`), and hard-blocked destructive/secret-path rules.
- `loop.ts` — generic multi-step tool loop (`runLoop`) running `fs` + `skill` + `exec` tools, enforcing `execMode` / `onApproval` / `onSideEffect` before execution, and bounding oversized tool outputs.
- `index.ts` — `DouSdk` class implementing the `Harness` contract, plus `createDouSdk()` factory.

## Rollout phases

1. **Phase 1 (shipped)**: Extract `src/harness.ts` + `packages/dou-sdk/`, move `Agent` onto the `Harness` contract, enforce zero SDK leakage in `scripts/lint-architecture.mjs`, and verify with V15.
2. **Phase 2 (shipped)**: Complete `@dou/sdk` with `SKILL.md` discovery/loading (`skills.ts`), controlled `exec` (`exec.ts`: process-group cleanup, env secret stripping, hard-blocked destructive/secret rules, `readonly`/`auto` modes, `onApproval` hook, and pre-execution `onSideEffect` accounting so crashed tasks with external side effects are never replayed), wired into Dou Core and client step wording, verified with V16.
3. **Phase 3 (shipped)**: Registered peer `packages/claude-sdk/` (`@dou/claude-sdk`) and `packages/codex-sdk/` (`@dou/codex-sdk`) as equal harnesses alongside `packages/dou-sdk/`, added `DOU_HARNESS` main-engine selection and `dou-tool delegate` isolated worker dispatch, added Day-1 zero-config workspace onboarding (`Workspace.open()` works on empty folders and Obsidian vaults without `AGENTS.md`/`INDEX.md`), added `dou-tool digest` for daily memory consolidation into `~/AI`, and enriched trace logging with `kind: "bridge"` and end-of-turn citation/link/effect counts (verified with V17).
