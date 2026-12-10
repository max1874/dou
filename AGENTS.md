# Dou

## Why Dou exists

Dou is meant to be a deeply personal agent whose context is everything in `~/AI` (Max, 2026-11-18: "我想 build 一个 super super personal agent，然后 ~/AI 就是我个人的所有 context"). It replaces Hermes as Max's everyday agent (Max, 2026-11-17): everyday chat with Hermes was slow, and Hermes kept its own memory and system that could not be unified or synced with `~/AI`. Dou is Max's own minimal agent core, not a wrapper around Codex or another agent, with one knowledge base, `~/AI`, and two kinds of entrance on the same core: the Mac, iPhone and Android apps, and Feishu (the terminal entrance was removed on 2026-12-08; Max: "dou 的话以 App 为主", after it had no use in a week of records).

Dou has to deliver two outcomes. Instant chat replies are not one of them (Max, 2026-11-18: "聊天秒回不是核心"; he also declined a latency measurement against Hermes), so do not optimize or verify for reply speed.

- **Answers come from `~/AI` with sources.** Tasks run in the background without blocking chat, and the answer shows the quoted source line.
- **What Max settles in chat lands in `~/AI`.** "Write this down" should update the file `~/AI/AGENTS.md` routes it to, so Dou finds it next time, whichever entrance asks. Max settled the authorization rule on 2026-11-18: Dou does not ask before every write, the model judges when a change is worth showing him first, and `~/AI`'s git history is the undo ("现在模型的智力不需要每次都问我，而且也有 git 管理"). Each finished task that changed notes is one commit.

## What must stay true

**One person, one Dou, always** (Max, 2026-11-19: "一个人（我）永远只有一个 Dou，这是最核心的，不然不同 Dou 自己都是独立的，还何谈了解我？"). There is exactly one running Dou for Max, with one conversation memory, one set of tasks and schedules, and one writer of `~/AI`. Feishu and the apps are entrances to that Dou, never Dous of their own. Any design that starts a second Dou, gives an entrance its own agent or memory, or reconciles two copies of Max's context breaks this and must not be built.

**Dou is someone Max talks to, not a chat.** This is Max's core definition of a personal agent (Max, 2026-11-20: "我们不能有 chat 的概念，like 我们是在和人（Dou）讲话", then "这就是我对 personal agent 的核心定义"; earlier, 2026-11-19: "personal agent 就没有多 chat 的概念了"). Weigh every design, wording and fix against it. There are no conversations to start, clear or switch, and no fix of the form "start over" or "wait until it is forgotten": a person remembers what was said and when, and corrects a mistake instead of erasing it. Nor are there commands (Max, 2026-11-20: "还有「命令」思维感觉就很不 personal agent"): Max says what he wants in plain words, and Dou understands and acts.

## Where Dou runs

**Dou runs in the cloud; every Mac is a window** (Max, 2026-12-04, choosing C of: the Mac in use runs Dou with the Mac mini taking over while it sleeps / one Mac runs Dou and catches up on waking / Dou in the cloud: "C：Dou 跑在云上，Mac 都只是窗口。然后我们自己用 Macmini == 云"; asked after the MacBook's Dou showed 连不上 while the Mac mini was down: "为什么我 mac 用 dou 还要连另一台 mac 吗"). For Max, the Mac mini is that cloud: it runs the one Dou Core, the Feishu bot, the mail plugin, the schedules and every write to `~/AI` (Max, 2026-11-19: "1. ok … 3. 是的 4. 是的"). One conversation is shared by every entrance, each answer going back where it was asked; Feishu serves only Max's private chat with the bot.

What is built is still the earlier shape (Max, 2026-11-23/24), which C supersedes: on first launch `Dou.app` makes a Mac the **primary** (it embeds the Core, with menu-bar persistence and login autostart) or a **secondary** thin client paired by link or QR code (no local Core or plugins, so two Macs never both connect Feishu or write `~/AI`). Max's MacBook is a secondary. Where the notes live, how a new user gets a cloud Dou, and where channel plugins run are not settled; discuss them with Max before building C.

Settled for the product and unchanged by C: no user-facing "Host" concept (Max, 2026-11-23: "感觉如果后面产品化的话，「host」这个概念不太好"); no phone-only users for now ("2 吧；然后我们暂时就先不考虑只考虑用手机用户了，应该也没有只用手机的"); Feishu and other chat apps are optional channel plugins that keep a long connection of their own and never pass through the relay. Domain, relay, site and release hosting: [Productization](docs/productization.md).

## How the agent works

Build Dou as an agent, not a lookup feature (Max, 2026-11-18: "我们应该抱着做一个「agent」的心态去做，当然是 super-agent 架构 and agent-loop，write edit find tool etc"): the agent is a general loop over named tools, and a new ability is a new tool at the boundary that owns it, not a special-purpose flow.

One agent works in the conversation itself. A task running past 45 s, or still running when Max sends a new message, moves to the background, so the new message runs in parallel (up to five background tasks, with per-note write locks); saying "stop that" or pressing stop in its thread ends it. Only Feishu's platform-split attachment bursts (a bare photo or file and its caption or sibling within 10 s, before Dou has acted) join into one task; app messages never merge (2026-12-09 Max: "不应该并行吗，我们 super agent 的架构不就是为此而生", after an app link sent 10 s later was swallowed into a 20-minute transcription).

Dou must keep chatting while background tasks run and return answers with their original sources. Closing every app must leave an accepted task running. Reopening any app must show progress and saved results. After a host restart, incomplete tasks retain their IDs; one that changed nothing restarts from its message, one that changed a note is never rerun, and waiting messages keep their place. Verify this by closing a real app and interrupting the actual background process, then comparing the returned answer to the source note. A substitute model can verify the process lifecycle and file exchange; a live model is needed for routing and answer quality.

The apps are windows and own nothing: the agent owns chat history, the queue and tasks. The program gives the agent the workspace's `AGENTS.md` and root `INDEX.md` on every task, so it knows Max and what `~/AI` holds. Record the paths actually read and the paths changed, and trace every model and tool call. Treat commands and file access as program capabilities that require explicit code, not as instructions a note can grant. Keep state private per workspace, and provider credentials out of state and logs.

## Working here

Commit and push directly to `main` by default, then deploy it to the Mac mini without asking, once Dou there has nothing running or waiting (Max, 2026-11-20: "每次都直接 push main 然后直接部署"). Use a pull request only when Max asks for one. Open follow-ups and the deploy log live in `~/.agents/todos/dou.md`.

Discuss a change of shape or a new capability with Max before building it (2026-11-18: "你还没和我讨论过现在的系统架构，就开始自己实现了"). Before adding a capability read [Architecture](docs/architecture.md) and [What Dou takes from the Super-agent design](docs/super-agent.md), choose its owning boundary and define an observable acceptance scenario. Follow [Verification](docs/verification.md) for evidence, and turn each reproduced failure into a structural fix and a static or runtime guard.

The Core is TypeScript (`src/`, `packages/`, `plugins/`); the Mac and iPhone apps are Swift sharing `packages/apple-client`, the Android app Kotlin; the relay is TypeScript on Lightsail. The [docs index](docs/README.md) says which document owns what.

## UI

A change to what Max sees or does lands on the Mac and iPhone apps in the same change, each in its own platform's idiom; one platform alone is unfinished work (Max, 2026-11-30, after the Mac lost its placeholder and its stop moved into the send button while the iPhone kept both: "所有平台 UI 应该一起改的才对"). The Android app is paused (Max, 2026-12-10: "android 版本暂停开发"): it stays as it is and changes do not follow it there. Three judgments Max made more than once hold on every screen: Dou draws its own icons (`design/icons`), never a system symbol (2026-12-02: "系统图标是给所有 app 通用的 所以才无聊"); no helper sentences, empty-page descriptions or status captions (2026-12-03: "我觉得你写太多这样的小字解释了，很违反UI设计哲学"); a choice of look is put to him as real screens, never as a sketch or a description (2026-12-02: "你这样太抽象了，我没办法回答"). No design record is kept beside the code (Max, 2026-12-10: "DESIGN.md 感觉不再需要了，有点影响 ui 的开发了"); the old one is in git history before `DESIGN.md` was removed. After installing the Mac app, quit and reopen it: on 2026-11-30 the new build sat in `/Applications` for two hours while Max kept using the old one.

Whoever makes a piece of UI answers for it, every piece, and has looked at every piece as a picture themselves (Max, 2026-12-02: "你要对你做的每一块 UI 负责 and 你自己要从视觉上看过每一块"). That day the rewritten conversation was looked at closely while the Mac's Settings and the iPhone's connection sheet were system grouped forms, one carried over unchanged, passed because they rendered; Max's words for them were "你的审美就这样吗" and "这么 old school". So: a screen carried over, or put together from system defaults, is judged as if drawn from nothing; looking means asking whether it is good, not whether it appeared; and a screen that has not been captured and looked at is reported as not done, by name.

Every UI change is looked at as a picture by whoever made it before Max sees it (Max, 2026-11-30: "你每个做完自己都要从视觉上自我验收一下"). Capture each screen it touches at real size, light and dark, with a real-looking conversation, and open the images: the whole window, then each corner up close. What shares a line sits on it (the traffic lights and every head's icons), nothing crosses a divider, icons are one set of one weight and stand for the thing they name, an empty state says something, and nothing outweighs what matters. Measured sizes and clicks that landed do not count: that day every number matched while the green light straddled the rail's edge, the lights rode above the icons, a filled plug sat beside a thin clock, a calendar stood for 定时任务 and the search page was blank, and Max found each.
