# Dou

## Why Dou exists

Dou is meant to be a deeply personal agent whose context is everything in `~/AI` (Max, 2026-11-18: "我想 build 一个 super super personal agent，然后 ~/AI 就是我个人的所有 context"). It replaces Hermes as Max's everyday agent (Max, 2026-11-17). Everyday chat with Hermes was slow, and Hermes kept its own memory and system that could not be unified or synced with `~/AI`. Dou is Max's own minimal agent core, not a wrapper around Codex or another agent. It has one knowledge base, `~/AI`, and two entrances on the same core: `dou` in a terminal on the Mac, and later Feishu through a Mac mini deployment.

Dou has to deliver two outcomes. Instant chat replies are not one of them (Max, 2026-11-18: "聊天秒回不是核心"; he also declined a latency measurement against Hermes), so do not optimize or verify for reply speed.

- **Answers come from `~/AI` with sources.** Tasks run in the background without blocking chat, and the answer shows the quoted source line.
- **What Max settles in chat lands in `~/AI`.** "Write this down" should update the file `~/AI/AGENTS.md` routes it to, so the other entrance reads it next time. Max settled the authorization rule on 2026-11-18: Dou does not ask before every write, the model judges when a change is worth showing him first, and `~/AI`'s git history is the undo ("现在模型的智力不需要每次都问我，而且也有 git 管理"). Each finished task that changed notes is one commit.

## Working here

Commit and push directly to `main` by default. Use a pull request only when Max asks for one.

Read [Architecture](docs/architecture.md) and [What Dou takes from the Super-agent design](docs/super-agent.md) before adding a capability. Choose its owning boundary and define an observable acceptance scenario before coding. Follow [Verification](docs/verification.md) for evidence and turn each reproduced failure into a structural fix and a static or runtime guard.

Build Dou as an agent, not a lookup feature (Max, 2026-11-18: "我们应该抱着做一个「agent」的心态去做，当然是 super-agent 架构 and agent-loop，write edit find tool etc"): a worker is a general agent loop over named tools, and a new ability is a new tool at the workspace boundary, not a special-purpose flow.

Dou must keep chatting while tasks run and return answers with their original sources. Closing the terminal must leave an accepted task running. Reopening the same workspace must show progress and saved results. After a host restart, incomplete tasks retain their IDs; one that changed nothing restarts from its brief, and one that changed a note is never rerun. Verify this by disconnecting a real terminal client and interrupting the actual background process, then comparing the returned answer to the source note. A substitute model can verify the process lifecycle and file exchange; a live model is needed for routing and answer quality.

Keep the terminal separate from the router and workers. The router owns chat history and can delegate. The program gives it the workspace's AGENTS.md and root INDEX.md on every turn, so it knows Max and what `~/AI` holds; only workers can read any other note. Each worker starts with Max's message, the router's brief, AGENTS.md and INDEX.md. Record the paths actually read and the paths changed. Treat commands and file access as program capabilities that require explicit code, not as instructions a note can grant.

Keep the macOS host in Swift and the agent in TypeScript. Use local IPC and private per-workspace state. Keep provider credentials out of state and logs.
