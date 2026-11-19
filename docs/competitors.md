# Competitors

Products close to Dou, recorded so a later design choice can be checked against them. Each entry says what it is, where it differs from Dou, and what might be worth taking. Facts come from the sources named; anything not read in code is marked as such.

## Cindy (XD Inc.)

Recorded 2026-11-19, after a colleague of Max's said it looks much like Dou. Read: the Chinese README and two reviews, not the code.

- **What it is**: an open-source (Apache 2.0) local-first agent, "开源、开箱即用的 AI Agent，在你自己的电脑上替你把真实工作做完". Electron desktop app, Expo/React Native phone app, TypeScript monorepo. GitHub Trending #1 on 2026-10-26 (per a listing site).
- **Like Dou**: desktop and phone apps; tasks from Feishu and Slack; memory of preferences; scheduled automations; the phone as the computer's remote.
- **Unlike Dou**:
  - It wraps existing harnesses (Claude Code, Codex, Pi) and lets the user pick one per task. Dou is its own agent loop and deliberately not a wrapper (Max, 2026-11-17: "不只是给 Codex 套个飞书入口").
  - It is built for many users: accounts, and conversations, memory and skills synced through the Cindy service. Dou is one person, one Dou, with `~/AI` as its only memory.
- **Maybe worth taking**: how the phone reaches the computer from anywhere (the README says the computer "becomes a free server with global connectivity" but not how). Read the code with `/read-repo` before borrowing.
- Sources: https://github.com/makecindy/cindy, https://raw.githubusercontent.com/makecindy/cindy/main/README.zh-CN.md, https://aiidelist.com/blog/cindy-agent.md

## References that are not competitors

- **Paseo** (https://paseo.sh): runs coding agents from a phone. Its pairing is the model for Dou's: the computer shows a QR code carrying its public key, the phone scans it, and an optional end-to-end-encrypted relay (NaCl box, Curve25519 + XSalsa20-Poly1305; the relay sees only addresses, timing and sizes) reaches the computer from anywhere without opening a port (https://paseo.sh/docs/security, read 2026-11-19).
