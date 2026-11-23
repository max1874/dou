# Dou

## Why Dou exists

Dou is meant to be a deeply personal agent whose context is everything in `~/AI` (Max, 2026-11-18: "我想 build 一个 super super personal agent，然后 ~/AI 就是我个人的所有 context"). It replaces Hermes as Max's everyday agent (Max, 2026-11-17). Everyday chat with Hermes was slow, and Hermes kept its own memory and system that could not be unified or synced with `~/AI`. Dou is Max's own minimal agent core, not a wrapper around Codex or another agent. It has one knowledge base, `~/AI`, and two entrances on the same core: `dou` in a terminal on the Mac, and later Feishu through a Mac mini deployment.

**One person, one Dou, always** (Max, 2026-11-19: "一个人（我）永远只有一个 Dou，这是最核心的，不然不同 Dou 自己都是独立的，还何谈了解我？"). There is exactly one running Dou for Max, with one conversation memory, one set of tasks and schedules, and one writer of `~/AI`. The terminal, Feishu and the macOS app are entrances to that Dou, never Dous of their own. Any design that starts a second Dou, gives an entrance its own agent or memory, or reconciles two copies of Max's context breaks this and must not be built.

**Dou is someone Max talks to, not a chat.** This is Max's core definition of a personal agent (Max, 2026-11-20: "我们不能有 chat 的概念，like 我们是在和人（Dou）讲话", then "这就是我对 personal agent 的核心定义"; earlier, 2026-11-19: "personal agent 就没有多 chat 的概念了"). Weigh every design, wording and fix against it. There are no conversations to start, clear or switch, and no fix of the form "start over" or "wait until it is forgotten": a person remembers what was said and when, and corrects a mistake instead of erasing it. Nor are there commands (Max, 2026-11-20: "还有「命令」思维感觉就很不 personal agent"): Max says what he wants in plain words, and Dou understands and acts.

Dou has to deliver two outcomes. Instant chat replies are not one of them (Max, 2026-11-18: "聊天秒回不是核心"; he also declined a latency measurement against Hermes), so do not optimize or verify for reply speed.

- **Answers come from `~/AI` with sources.** Tasks run in the background without blocking chat, and the answer shows the quoted source line.
- **What Max settles in chat lands in `~/AI`.** "Write this down" should update the file `~/AI/AGENTS.md` routes it to, so Dou finds it next time, whichever entrance asks. Max settled the authorization rule on 2026-11-18: Dou does not ask before every write, the model judges when a change is worth showing him first, and `~/AI`'s git history is the undo ("现在模型的智力不需要每次都问我，而且也有 git 管理"). Each finished task that changed notes is one commit.

## Working here

Commit and push directly to `main` by default, then deploy it to the Mac mini without asking, once Dou there has nothing running or waiting (Max, 2026-11-20: "每次都直接 push main 然后直接部署"). Use a pull request only when Max asks for one.

Read [Architecture](docs/architecture.md) and [What Dou takes from the Super-agent design](docs/super-agent.md) before adding a capability. Choose its owning boundary and define an observable acceptance scenario before coding. Follow [Verification](docs/verification.md) for evidence and turn each reproduced failure into a structural fix and a static or runtime guard.

Build Dou as an agent, not a lookup feature (Max, 2026-11-18: "我们应该抱着做一个「agent」的心态去做，当然是 super-agent 架构 and agent-loop，write edit find tool etc"): the agent is a general loop over named tools, and a new ability is a new tool at the boundary that owns it, not a special-purpose flow. The shape, agreed with Max on 2026-11-18: one agent works in the conversation itself; a task the program sees running past a threshold (30 s to start, to be tuned from traces) or that Max sends away with `/bg` moves to the background; messages wait in a queue until then ("可以"). Discuss a change of shape or a new capability with Max before building it (2026-11-18: "你还没和我讨论过现在的系统架构，就开始自己实现了").

Dou must keep chatting while background tasks run and return answers with their original sources. Closing the terminal must leave an accepted task running. Reopening the same workspace must show progress and saved results. After a host restart, incomplete tasks retain their IDs; one that changed nothing restarts from its message, one that changed a note is never rerun, and waiting messages keep their place. Verify this by disconnecting a real terminal client and interrupting the actual background process, then comparing the returned answer to the source note. A substitute model can verify the process lifecycle and file exchange; a live model is needed for routing and answer quality.

Max's one Dou runs on the Mac mini (Max, 2026-11-19: "1. ok … 3. 是的 4. 是的"): one conversation shared by every entrance, each answer going back where it was asked. Nothing of Dou runs on Max's Mac for now ("这台 mac 上不会有 dou 的（暂时）"); the macOS app runs on the Mac mini. The terminal Dou that once ran on the Mac was a second Dou, from reading "分开吧先" (keep the conversations apart for now) as two Dous; it was deleted on 2026-11-19 ("删"). Feishu serves only Max's private chat with the bot.

**Productization shape** (Max, 2026-11-23): no user-facing "Host" concept ("感觉如果后面产品化的话，「host」这个概念不太好"). Ship Dou as an **all-in-one desktop app** (`Dou.app` embeds the background core daemon with menu-bar persistence and login autostart, like DSH Desktop / Ollama); other devices (phone or a second Mac) connect from Settings via pairing when needed. Do not design for phone-only (no-desktop) users for now ("2 吧；然后我们暂时就先不考虑只考虑用手机用户了，应该也没有只用手机的"). Official brand domain: `yourdou.com` (registered on Spaceship, DNS on Cloudflare).

Keep the terminal separate from the agent. The agent owns chat history, the queue and tasks. The program gives it the workspace's AGENTS.md and root INDEX.md on every task, so it knows Max and what `~/AI` holds. Record the paths actually read and the paths changed, and trace every model and tool call. Treat commands and file access as program capabilities that require explicit code, not as instructions a note can grant.

Keep the macOS host in Swift and the agent in TypeScript. Use local IPC and private per-workspace state. Keep provider credentials out of state and logs.
