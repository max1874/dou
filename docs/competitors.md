# Competitors

Products close to Dou, recorded so a later design choice can be checked against them. Each entry says what it is, where it differs from Dou, and what might be worth taking. Facts come from the sources named; anything not read in code is marked as such.

## Cindy (XD Inc.)

Recorded 2026-11-19, after a colleague of Max's said it looks much like Dou, from the Chinese README and two reviews. Its code had already been read on 2026-10-28 (40 files on approvals, harness boundaries, memory and the device link, at commit `2ef024d`): `~/AI/2026/1028-cindy-读仓库/README.md`. The 2026-11-19 entry missed that reading; the points below marked "10-28" come from it.

- **What it is**: an open-source local-first agent (the client is Apache 2.0 per its README; the service behind its accounts, sync and relay is not in the repository, 10-28), "开源、开箱即用的 AI Agent，在你自己的电脑上替你把真实工作做完". Electron desktop app, Expo/React Native phone app, TypeScript monorepo. GitHub Trending #1 on 2026-10-26 (per a listing site).
- **Like Dou**: desktop and phone apps; tasks from Feishu and Slack; memory of preferences; scheduled automations; the phone as the computer's remote.
- **Unlike Dou**:
  - It wraps existing harnesses (Claude Code, Codex, Pi) and lets the user pick one per task. Dou is its own agent loop and deliberately not a wrapper (Max, 2026-11-17: "不只是给 Codex 套个飞书入口").
  - It is built for many users: accounts, and conversations, memory and skills synced through the Cindy service. Dou is one person, one Dou, with `~/AI` as its only memory.
- **How its phone reaches the computer** (10-28): through an authenticated relay on Cindy's service, with the phone and computer signed in to the same account, plus an optional direct link negotiated over that relay (`packages/device-link/src/directNegotiation.ts`). The phone keeps the messages it has seen in a private file with no size limit or expiry, although its README calls the phone a pure remote. Dou already has its own relay ([relay](relay.md)), so there is nothing left to take here.
- **Maybe worth taking** (10-28): how its agent screen layers information. While a task runs, the screen shows its latest real activity; when the task is done, the steps fold away and the answer stays. An approval says what will be done, why Max is being asked, and how far the permission reaches. The code is at `apps/desktop/src/renderer/components/chat/WorkGroupBlock.tsx:381` and `components/new-chat/PermissionPrompt.tsx:111` at that commit.
- **How it reaches Gmail** (read 2026-11-29 at `fa14f2ad`): a built-in `google-gmail` plugin with Google OAuth on XD's own Desktop client, injected into official builds at build time (`apps/desktop/.env.example`, `XDT_FILO_GOOGLE_CLIENT_ID`); a plugin can also declare a server-side `tokenBroker` for the code exchange, and a user-defined client is accepted (`apps/desktop/src/shared/ghost.ts:3087`). It is preparing Google's review materials scope by scope (`docs/product-rules/mail-card.md`), so it is taking the verification-plus-CASA path under XD's name; whether it has passed is unknown. Separately, its vendored opencli drives the Gmail web page with the user's own browser sign-in, with no API at all.
- Sources: https://github.com/makecindy/cindy, https://raw.githubusercontent.com/makecindy/cindy/main/README.zh-CN.md, https://aiidelist.com/blog/cindy-agent.md

## Linger (SimplexAI)

Recorded 2026-11-20, from a QbitAI article Max shared that day. Read: the website, one news article and the READMEs of two GitHub repositories, not the code. The website links to `simplexai-labs/linger`, which was not opened; `oldwinter/linger` says it is a fork of it, and `aituringflow/linger` disagrees with it on licence (MIT against "based on Apache 2.0 with additional conditions") and on the runtimes it manages. Downloads say "Coming soon"; hosted access is through an early-access list.

- **What it is**: "Your personal agent, on your own computer", by Tony Zhang (张博), formerly DeepSeek-VL's project lead. A desktop app for macOS, Windows and Linux, with text and voice. A Docker Compose server lets several computers share one Linger.
- **Like Dou**: one resident agent ("Another Me"); long work goes to the background while the chat stays free; it messages you only when something needs you.
- **Unlike Dou**:
  - It drives existing runtimes (the website names Claude Code, Codex and Pi) and builds teams of agents. Dou is its own agent loop.
  - Its memory is extracted for you: every night it builds a wiki with a page per person or thing from mail, chats and meetings (fact extraction and search by Hindsight), and a nightly "Dreaming" pass rewrites its own decision rules. Dou's memory is `~/AI`, notes Max keeps, in git, with quoted source lines in answers. This is the arrangement Max left Hermes over: a memory of its own that cannot be unified with `~/AI`.
  - It is proactive: it watches mail, calendar and Slack. It operates apps and the user's everyday Chrome with its existing sign-ins (Cua), waits for approval before sending an email, and lets the user take over when it is stuck. Dou acts only on messages and on the jobs in `定时任务.md`.
  - Local models come first, on SimplexAI's own engine PolyStrata (claimed 45.5 tokens/s for a 125B model on a 12 GB RTX 3060; self-reported, like its 95% on the LoCoMo memory benchmark). Dou uses DeepSeek.
- **Maybe worth taking**, all for capabilities Dou has named but not designed ([super-agent](super-agent.md), "Waiting for a capability"): watching mail and calendar and speaking only when needed, started in a record-only mode; approval before an outward action; a nightly pass, which in Dou's form would propose the day's settled-but-unwritten facts as edits to `~/AI` rather than build a second store.
- **How it reaches Gmail** (read 2026-11-29 in `simplexai-labs/linger` at `f38352c`, `.env.example`): through Composio Managed Auth, a hosted integration service whose own Google app signs the user in; a deployment supplies a Composio API key, and mail then passes through Composio's servers. Linger itself holds no Google client and needs no Google verification.
- Sources: https://heylinger.com/, https://news.pedaily.cn/202611/572130.shtml, https://github.com/oldwinter/linger, https://github.com/aituringflow/linger, https://github.com/simplexai-labs/PolyStrata

## References that are not competitors

- **Paseo** (https://paseo.sh): runs coding agents from a phone. Its pairing is the model for Dou's: the computer shows a QR code carrying its public key, the phone scans it, and an optional end-to-end-encrypted relay (NaCl box, Curve25519 + XSalsa20-Poly1305; the relay sees only addresses, timing and sizes) reaches the computer from anywhere without opening a port (https://paseo.sh/docs/security, read 2026-11-19).
