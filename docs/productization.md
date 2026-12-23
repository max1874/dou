# Productization

On 2026-11-20, after comparing Dou with Linger ([competitors](competitors.md)), Max asked how Dou could become a product. On 2026-11-23 and 2026-11-24, Max settled the product shape, domain, and server split (recorded in `AGENTS.md`).

## Direction since 2026-12-04: Dou runs in the cloud

Max chose C of three options (Max, 2026-12-04: "C：Dou 跑在云上，Mac 都只是窗口。然后我们自己用 Macmini == 云"): no Mac app runs the Core or picks a role; every Mac, like every phone, is a window onto a Dou that runs elsewhere, and for Max the Mac mini is that cloud. This supersedes the two Mac roles below, which are still what the app does. Open before building, to discuss with Max: where a user's notes live, how a new user gets a cloud Dou, and where channel plugins (Feishu, mail) run. It also reopens the deferred hosting question further down.

## Settled shape (Max, 2026-11-23 / 2026-11-24), as built

**All-in-one local-first desktop app (`Dou.app`), open source and self-hosted first; E2E relay for away-from-home access.**

- **No user-facing "Host" concept** (Max, 2026-11-23: "感觉如果后面产品化的话，「host」这个概念不太好"). Ship one `Dou.app` that embeds the background core daemon with menu-bar persistence and login autostart (like DSH Desktop / Ollama).
- **Two Mac roles, still one Dou** (Max, 2026-11-24: "可以"). On first launch, a Mac picks once:
  1. **Primary Mac** ("在这台电脑运行我的 Dou"): runs the embedded Dou Core, scheduled jobs, Feishu/Mail plugins, and `~/AI` (or user's memory folder) writes.
  2. **Secondary Mac / Phone** ("连接到我已有的 Dou"): thin client paired via QR/link, running zero local Core or plugins (LAN direct at home, E2E relay away from home), so two Macs never double-connect Feishu or conflict on files.
- **Moving or restoring notes** (Max, 2026-12-01). If the notes folder is missing, the owner picks it again on the primary Mac, and Dou carries on with the same conversation, tasks and device pairings.
- **No phone-only (no-desktop) users for now** (Max, 2026-11-23: "2 吧；然后我们暂时就先不考虑只考虑用手机用户了，应该也没有只用手机的"). Cloud-hosted Dou containers remain deferred.
- **What sets Dou apart**: plain Markdown notes as transparent, user-owned memory, git commits as undo, verified line citations, and local-only plugins (`Feishu`, `Mail`, etc. run on the primary Mac and never route secrets or chat through the relay server).
- **Brand & infrastructure (live since 2026-11-24)**:
  - Domain: `yourdou.com` (Spaceship registrar, Cloudflare DNS).
  - Site & privacy policy: Cloudflare Pages (`yourdou` project → `https://yourdou.com/`, `/zh/`, `/privacy/`, `/zh/privacy/`).
  - E2E relay: `wss://relay.yourdou.com` on existing AWS Lightsail Singapore (`/opt/dou-relay` behind Caddy TLS).
  - Distribution: notarized DMG and Sparkle zip on GitHub Releases, with `appcast.xml` at the repository root (`scripts/release-mac`, [apps](apps.md#building-and-deploying)); the iPhone app on TestFlight.

## Main risk: day one

Dou is useful to Max because `~/AI` has a page about him (`Me/关于我.md`) and an `INDEX.md` that says what goes where, built with agents over months. With an empty folder or an untidy Obsidian vault, Dou is a chatbot that searches files. So the product has to be useful on day one (expanded 2026-11-21):

- **What `~/AI` is to a new user:** not a prerequisite the user prepares beforehand, but Dou's transparent local "Memory Folder" (plain Markdown + local git) that Dou initializes automatically with a minimal starter skeleton and grows naturally through everyday conversation — while still adopting an existing `~/AI` or Obsidian vault without failing when either note is absent.
- **Import:** for an existing notes folder, Dou reads it once and drafts `INDEX.md` and the page about the user for the user to confirm.
- **Growth:** "Write this down" keeps adding to the notes. This is already the second outcome Dou must deliver.

## Open question: phone-only users & hosting topologies (recorded 2026-11-21, deferred)

Running Dou Core solely inside an iPhone app breaks background tasks, scheduled jobs, local CLIs, and multi-device unity. Instead, keep Dou Core portable (cross-platform Node + plain Markdown/git + HTTP/Relay) so the exact same clients and core can run on three hosts:

1. **Embedded in the Mac app** (zero setup; runs while the Mac is awake).
2. **Self-hosted 24/7** on a Mac mini or Linux VPS (current setup).
3. **Future paid per-user Cloud Dou container** for phone-only users (always-on, real background/schedule/CLI, fully exportable via `git clone` back to self-hosting).

Whether and when to build option 3 is deferred until after Max's own Dou and the second-user self-hosted test.

## Gaps before someone else can install it

In order of how much they block:

1. **First installation by another person.** The Mac app bundles its supervisor, Core, Node and Git. A primary picks a notes folder and supplies its API key during setup (saving a new one in Settings restarts the Core); a secondary pairs with that primary. On an isolated installation with a substitute model, the primary's terminal quoted a line from the selected folder, a paired client corrected it, and the terminal quoted the correction. Signing for public distribution, a new person's actual account and an unattended system login still need observation.
2. **External OAuth & plugin setup.** Built-in Gmail OAuth (`dou-mail` GCP project) was already marked In production when inspected on November 25. At that reading Max had authorized four accounts, and new users still saw Google’s unverified-app screen. Both Gmail scopes are restricted, so one-click sign-in for other people needs Google verification plus a CASA Tier 2 assessment by a paid lab, renewed yearly. On 2026-11-27 Data Access (scopes, usage justification, demo video `https://youtu.be/z8zKstLG-oc`) was saved, but the verification request was left unsubmitted because submitting commits to CASA. A survey of 27 open-source mail clients and agents found no CASA exemption for local apps: Thunderbird Android/K-9, Mailspring, FairEmail and MailMate all had to do it, and shared unverified clients were revoked (gmvault, Mailpile). The free routes all have the user bring credentials: their own OAuth client (Roundcube, Nextcloud Mail, n8n and Home Assistant self-host, gogcli, OpenClaw, Gmail MCP servers), ideally created in Google's **Personal mode** (only the creating account can authorize; no verification, user cap, 7-day expiry or warning screen; a new-project-only, permanent choice; Workspace admins may still need to allow Gmail), or an app password over IMAP/SMTP (Delta Chat, aerc; needs 2-Step Verification, unavailable under Advanced Protection and on many Workspace accounts). Max chose the bring-your-own-client route on 2026-11-29 ("那我们也走这条吧"); the primary Mac now guides a user through creating their personal project, enabling Gmail and importing the Desktop client JSON into the existing mail plugin. The next field observation is a new person completing Google's consent and reading their own first message. [First connection](plugins.md#connect-your-own-gmail-account) Cindy ships its own client and prepares Google's review; Linger hands sign-in to Composio ([competitors](competitors.md#connect-a-personal-gmail-account)). Feishu remains an optional local channel plugin.
3. **Max-specific defaults.** Beijing time, lunar dates, and Chinese-only prompts/copy.
4. **Distribution & client parity.** The notarized macOS release and Sparkle updates exist (`scripts/release-mac`); no public download is linked yet. Android has never been accepted on a device.

*(Already resolved: zero-config workspaces without pre-existing `AGENTS.md`/`INDEX.md` landed in `06a1f0d`; App Store Connect Paid Applications agreement is signed and TestFlight build `0.1.0 (5)` is live; `yourdou.com` and `wss://relay.yourdou.com` are live.)*

## First step: a second user

Install Dou on a friend's Mac, with their own Obsidian vault, and write down every point where they get stuck.

Acceptance: without Max's help, they install it, ask a question about their own notes and get an answer with its source line. They then say "write this down" and see the note change.

## What Max's Dou costs in model tokens

Measured 2026-12-18 (Max: "计算一下我们的 token 成本，提供付费订阅") from every `model` line in the Mac mini's trace, 2026-12-04 to 12-18 (15 days, 200 tasks, 1,423 calls), each call priced at DeepSeek's published `deepseek-flash` rates read the same day (<https://api-docs.deepseek.com/quick_start/pricing>, per 1M tokens: cache hit $0.006, miss $0.30, output $1.20 at peak, half off-peak; server-side search billed as tokens since 2026-11-18):

| | Tasks | Cost | Per task: median / p90 / max |
| --- | --- | --- | --- |
| Max's messages | 149 | $1.06 | $0.0047 / $0.011 / $0.084 |
| Scheduled jobs | 51 | $0.20 | $0.0028 / $0.0066 / $0.022 |
| All | 200 | $1.26, about $2.5 a month | |

92% of message input tokens hit DeepSeek's cache (46.3M of 49.5M). Not included: speech transcription (Doubao), the relay server, the Mac mini, and the memory injection still to be built (about $0.001 a message by the 2026-12-17 offline check). The figure is priced from the trace, not read from DeepSeek's bill.

The same day Max dropped submitting the iPhone app to App Review with a paid subscription ("算了 dou 是开源的"), after hearing that a reviewer would need a demo Dou to pair with and that a subscription would mean Dou supplying the model through a metered proxy. The iPhone app stays on TestFlight for Max.

## Decisions waiting on Max

Each comes with a recommendation.

1. **Purpose.** Reputation and open-source standing first, not revenue. Charge for the relay once it and the phone apps are steady.
2. **First users.** Chinese-speaking developers and knowledge workers who keep Markdown notes and use Claude Code or Codex, the people most like Max.
3. **Order.** Finish Max's own Dou first (iPhone TestFlight, deploying the v2 apps; Android paused since 2026-12-10), then the second-user step.
