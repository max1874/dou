# Competitors

Products close to Dou, recorded so a later design choice can be checked against them. Reviewed 2026-11-30 to 2026-12-01 across 54 products: 31 in the first survey and 23 added on December 1. On 2026-12-14 the OpenClaw family was dropped (Max: "claw 系的都可以删了"; list below) and the messaging assistants of the second half of 2026 were added from press coverage, untried. Evidence is the publisher's documentation or released code, and for the open-source products (Hermes Agent v0.23.5, Linger Desktop 0.1.12 Beta, Cindy v0.1.150, Reflect Open v0.20.0) local runs on synthetic notes with isolated workspaces and a local model substitute. No hosted product was signed into. A published feature says what to try, not that it works. Dou's own observations used the same substitutes unless marked live. The per-product run tables were removed on 2026-12-02; `git log -- docs/` holds them.

## What each everyday request showed

### Start with the notes I already have

- **Dou now:** the primary Mac adopts an existing folder, or a folder inside a larger Git repository (pull and push then stay with the owner). The first answer names the file and a verified line. A paired client's correction lands as one commit and the terminal quotes the new line. A search limited to one folder reads only that folder. The public setup guide is at [yourdou.com](https://yourdou.com/#setup); there is no public download yet.
- **Others:** hosted products copy uploads, or edit a local folder only while their desktop app runs (Claude Cowork, Manus My Computer, Gemini on Mac).
- **Gap:** no independent first install by another person with their own provider and a second physical device; every run used one Mac and a substitute model.

### Remember a correction

- **Dou now:** a correction replaces the line in the routed note as one commit. The earlier answer keeps the quotation it used; a later answer from another entrance quotes the new line. A background task that rereads a note after a correction cites the revised line. History search and recall also find words that appear only in an answer's saved quotation, as Max chose. A daily review across Beijing midnight quotes yesterday's original words and today's corrected note.
- **Field evidence (primary Mac, traces 2026-11-19 to 12-01):** 65 verified references from 35 of 192 traced tasks. In 21 tasks, 40 quoted passages were absent from the model's input and read before citing. 24 references cited text an earlier Dou task had written, up to 49 hours before. On December 1, 53 of the 65 were still at their recorded line, 3 had moved within the file, 8 were reworded and 1 path was gone. The numbers show retrieval works; they are not a success rate.
- **Others:** Claude cites past chats and keeps superseded memory lines; Perplexity Brain links each entry to its source; Lindy versions its files. Linger keeps both dated versions but still ranked the newer one first when asked as of the earlier date.
- **Gap:** no naturally occurring cross-entrance correction where a live model chose between the original words and the current note unaided.

### Finish something while I'm away

- **Dou now:** an accepted task keeps its number across a closed terminal and a Core restart. A waiting result counts as delivered only once a terminal has printed it, and a reconnecting terminal continues the same answer. An outside action whose receiver accepted it just before a crash is reported uncertain and not repeated; the receiver counted one.
- **Others:** hosted cloud modes (Claude Cowork, Manus, Gemini Deep Research, 豆包 cloud computer) keep working with the device closed; Perplexity Personal Computer needs the computer on.
- **Gap:** all work runs on the primary Mac; when it is off nothing runs (a hosted Dou is deferred, [productization](productization.md)).

### Show me the email before sending

- **Dou now:** confirmation binds to the exact version on screen, with From, To, Cc, subject and body shown literally (a Mac app once rendered `stage*two*@…` as `stagetwo@…`). A provider-side edit, an old screen, or a "好" that answers a different question sends nothing; cancelling sends nothing. A lost Gmail or SMTP receipt is reported uncertain, and repeating the confirmation after a restart left the receiver at one.
- **Others:** Cindy's Gmail card and a Hermes community Gmail plugin each sent the previewed message once and refused repeats; Linger rereads the draft and refuses if it changed; Gobii locks recipients and versions edits. Manus, Microsoft Cowork, Muse and ChatGPT dot document per-message approval. No product documents what a lost provider receipt leads to.
- **Gap:** only mail has this design. Other outward actions (purchases, messages to other people) need their own before Dou may take them.

### Tell me when mail arrives

- **Dou now:** Max names a Gmail mailbox from any entrance, and each new message is posted into his conversation as a notice with sender and subject, without a model call (a channel owned the watch until 2026-12-15, and no entrance in use could name one). A pause skips its interval. [Plugins](plugins.md#new-mail)
- **Others:** Perplexity, Lindy, Notion, Grok, Gemini and Manus offer mail triggers with a chosen destination and a pause; none documents catch-up or a duplicate count. Linger skips the lost interval when Gmail history expires; Dou rescans the inbox from the subscription's start.
- **Gap:** mail removed from the inbox during an outage can be missing (Dou posts a gap notice), and no real personal mailbox has been watched yet.

### Remind me even if I'm away

- **Dou now:** reminders are lines in a Markdown note. After downtime each job contributes its latest missed occurrence, all in one chronological summary marked late; a paused job stays silent; a second restart adds nothing. A reminder added just before its deadline survives a restart across it. Sparse and far rules (February 29, the fifth Monday of February, a date in 2032, lunar months, an outage until 2035) give the right next date. A real Feishu request on December 1 registered a reminder visible from the paired Mac. [Scheduled tasks](schedule.md#missed-occurrences)
- **Others:** Hermes resends a missed reminder only within its two-minute grace unless catch-up is enabled per job, and it rejected the fifth-Monday rule. Cindy drops a one-off that fell due while they were stopped.
- **Gap:** since 2026-12-23 a reminder is in the apps and pushed to the iPhone, no longer sent to Feishu. A push that cannot connect is tried again for an hour, not across a restart; delivery at a real deadline is still to be observed.

### A decision spoken in a voice message

- **Dou now:** voice and audio files are not transcribed; a decision said only in a recording cannot be found later.
- **Others:** Claude dictation, ChatGPT Record and Siri Live Rewind keep text and discard the audio; Feishu Minutes links transcript text to playback.

### Two files with the same name

- **Dou now:** each upload keeps its message's date and path. After restart, a terminal question about yesterday's file read the right one; searching by filename finds both under their dates; a Feishu reply with a new same-name file is kept apart from the quoted one.
- **Gap:** an old ordinary file cannot be downloaded from Dou's apps.

### Photos sent earlier

- **Dou now:** app history reopens the JPEG the model received, in its original position, after eviction and restart; a missing file is reported unavailable in its place. A Feishu reply to an older photo keeps the quoted photo apart from the new ones.
- **Gap:** recall returns the words of an old exchange but not its pixels, so a detail only visible in an old photo cannot be read on a later question. Hermes (`session_search` and its vision tool) can bring the old image back to the model.

### A detail deep in a long conversation

- **Dou now:** recall returns excerpts around each match in byte-bounded pages; before November 30 it cut a 3,689-character reply before the answer. Hermes returned the detail in the same test.
- **Gap:** the search words were given; when a live model decides to search is unmeasured.

### Two messages joined across midnight

- **Dou now:** joined inputs keep their own sending times, so recall by day returns each day's sentence and the joint answer sits with the last input.

### Undo an earlier note change

- **Dou now:** undo is a plain `git revert` of the task's commit, offered on the original message, also from history after the task leaves recent memory. A later edit to the same lines, or local changes in the note, is reported as a conflict and the note is left alone.
- **Others:** Hermes checkpoints restore the whole file, including later agent edits, and skip a file a person edited.
- **Gap:** an owner's uncommitted edit in the same note blocks undo until it is committed.

### Connect a personal Gmail account

- **Dou now:** the owner brings their own Google Desktop client (Max, 2026-11-29), and Google returns to a listener on the primary Mac. Declining consent added no account; the token survived a restart. [Plugins](plugins.md#connect-your-own-gmail-account)
- **Others:** Hermes' Workspace skill also takes the owner's client. Cindy ships its own client and is preparing Google's review; Linger hands sign-in to Composio's hosted app.

## Dou's open gaps

1. Live-model evidence: a natural cross-entrance correction, when the model decides to search, and choosing a photo from a vague description.
2. Another person's first install from a public, signed download with their own provider and a second physical device.
3. Old photos' pixels do not come back to the model on recall.
4. Voice and audio are not transcribed.
5. A Feishu acknowledgement lost for more than an hour can produce a second copy.
6. Outward actions other than mail have no approval design.
7. Historical files cannot be downloaded from the apps.
8. Nothing runs while the primary Mac is off.
9. Mail removed during an outage can be missing, and no real mailbox has been watched.
10. Undo stops at an owner's uncommitted edit in the same note.
11. One-click Gmail for others would need Google verification and a yearly CASA assessment ([productization](productization.md)).

## Products compared

| Product | What it is, and the point that matters for Dou |
| --- | --- |
| [ChatGPT dot](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot) | One dot per person across ChatGPT, Slack, Messages and its own mailbox, with its own cloud computer; one main conversation with a thread per task; below. |
| [Perplexity Personal Computer](https://www.perplexity.ai/en-GB/hub/academy/personal-computer-for-mac) | An always-on Mac with authorized folders, approved from an iPhone; Brain links each memory to its source; mail automations post to Slack. |
| [Hermes Agent](https://hermes-agent.nousresearch.com/docs/user-guide/features/memory) | The agent Dou replaces for Max: its own memory beside the notes, session search, cron with a two-minute grace, optional file checkpoints. |
| [Linger](https://github.com/simplexai-labs/linger) | SimplexAI's resident desktop agent, below. |
| [Cindy](https://github.com/makecindy/cindy) | XD Inc.'s local-first agent, below. |
| [Today](https://today.ai/) ([todayai.cn](https://todayai.cn/)) | One long conversation with background tasks beside it, living memory the user can edit, morning and evening briefs; below. |
| [naiwa](https://github.com/williamjinq/naiwa) | A friend of Max's open-source Muse: an iPhone app over Cloudflare, routing chat that delegates to background workflows; below. |
| [Meta Muse](https://www.meta.com/en-gb/help/superintelligence/1149305437517250/), [Hark](https://hark.com/using-hark) | Hosted agents with their own email address or cloud computer; Muse revises a draft by deny-and-describe; Muse below. |
| [Claude with Cowork](https://support.claude.com/en/articles/15520349-use-claude-cowork-on-web-desktop-and-mobile) | Cloud sessions on every device; local folders only while the desktop app runs; cites past chats. |
| [Google Gemini](https://blog.google/innovation-and-ai/products/gemini-app/personal-intelligence/), [Gemini Notebook](https://support.google.com/gemininotebook/answer/16215270?hl=en) | Personal Intelligence and Tasks with Gmail monitors; a notebook whose Drive sources refresh. The Gemini agent (2026-12-14) is one ongoing conversation that messages first; below. |
| [Microsoft Copilot / Cowork](https://learn.microsoft.com/en-us/copilot/cowork/use-cowork) | Tasks synced across devices; send approval per message, recipient or domain. |
| [Manus](https://www.manus.im/features/automations), [Cue](https://manus.im/blog/introducing-manus-2-0) | Automations on mail events; an editable Gmail card with send, draft-only or cancel. Cue (Manus 2.0, 2026-09-28) is a team of agents, below. Manus is independent: Beijing blocked Meta's purchase, and it has run on its own since 2026-09-01. |
| [Lindy](https://www.lindy.ai/docs/teammate/routines), [Poke](https://poke.com/docs) | Messaging-first assistants; Lindy versions its memory files, Poke keeps a dated journal. Poke (March 2026) started the texting-assistant wave; Cognition bought its maker in July. |
| [Instinct](https://theagentlog.com/updates/2026-12-10-instinct-app-whatsapp-exit/) | Invite-only assistant reached by text (iMessage, RCS, Signal, Telegram) that books and buys for its user; its own app from 2026-12-10, when Meta closed WhatsApp to outside assistants from 12-14 outside Europe, Brazil and Turkey. |
| [Tomo](https://www.tomo.ai/blog/tomo-acquires-fae), [Town, Tab, Wajo, Folk, Caddy, Martin, Iris, Underdog](https://techcrunch.com/2026/11/21/all-the-ai-agents-that-can-live-in-your-text-messages/) | Text-message assistants: Tomo joins group chats, Town handles work mail, calendar and Slack, Wajo's Fo has its own email, phone number and card, Folk its own cloud computer, Iris runs on Hermes; Underdog is a desktop app with an on-device model. [Ask Proxy](https://www.webull.com/news/15344482450367488) (2026-08) works by text alone. |
| [Tencent Handy Bot](https://news.pedaily.cn/202610/570310.shtml) | A personal assistant in closed beta inside WeChat (press, 2026-10); untried. |
| [小豆](https://www.doubao.com/xiaodou/legal/xiaodou_privacy), [豆包](https://www.doubao.com/legal/memory_faq) | ByteDance assistants sharing one account memory; 豆包 work tasks on a local or cloud computer. |
| [豆包工作伙伴 on Feishu](https://aily.feishu.cn/hc/1u7kleqg_jsmwydi4) | A tenant-permissioned partner in Feishu with mail-event triggers. |
| [Tencent ima](https://ima.qq.com/download) | A knowledge-base copilot over imported folders. |
| [Qwen App](https://apps.apple.com/cn/app/id6466733523) | Phone requests run on a paired PC. |
| [Siri AI](https://www.apple.com/newsroom/2026/09/siri-ai-a-profoundly-more-capable-and-personal-assistant-is-here/), [Alexa+](https://www.aboutamazon.com/news/devices/alexa-plus-web-ai-assistant) | Device assistants using personal context; conversation history follows the account. |
| [超级小爱](https://hyperos.mi.com/), [Huawei Xiaoyi](https://consumer.huawei.com/cn/support/content/zh-cn16091809/), [HONOR YOYO](https://www.honor.com/cn/magic-os/) | Phone assistants with system memory; a locked Huawei phone asks for unlock before a scheduled skill runs. |
| [Rowboat](https://github.com/rowboatlabs/rowboat), [Letta Code](https://docs.letta.com/configuration/memory) | Local Markdown or Git-backed memory; Letta marks a one-off over five minutes late as missed. |
| [Khoj](https://github.com/khoj-ai/khoj), [Pipali](https://github.com/khoj-ai/pipali) | An Obsidian index with passage sources (Khoj Cloud closed 2026-04-15); a desktop agent on local files. |
| [Reflect Open](https://github.com/team-reflect/reflect-open) | A Markdown folder with chat citations by note title; an ID deep link survives a rename. |
| [Notion Agent](https://www.notion.com/help/custom-agents), [Craft](https://www.craft.do/assistant), [Motion](https://www.usemotion.com/help/knowledge-management/docs), [Saner.AI](https://www.saner.ai/) | Note and planning assistants; Notion agents trigger on a chosen inbox and can require send approval. |
| [Omi](https://www.omi.me/pages/learn-conversations-summaries-and-tasks), [Proton Lumo](https://proton.me/support/lumo-memory) | Wearable transcripts and tasks; private assistant with editable memory and paused schedules. |
| [Mistral Vibe](https://docs.mistral.ai/vibe/work/web/safety-and-approvals), [Gobii](https://docs.gobii.ai/using-gobii/review-before-send), [Grok](https://x.ai/news/grok-automations) | Connected cloud agents; Gobii versions an edited draft for review, Grok filters new-mail triggers. |
| [Yandex Alice AI](https://alice.yandex.ru/support/ru/assistant/chat/agent-act) | A cloud agent that continues with the phone off. |

Counted once per product a person can enter; aliases count once. Left out: Mem (read-only from 2026-12-18, closing 2027-01-15), Limitless, LettaBot (archived), NAVER's Place Agent (single-purpose). Dropped on 2026-12-14 as the OpenClaw family: OpenClaw, nanobot, NanoClaw, PicoClaw, Moltis, QwenPaw, Kimi Claw, MaxClaw, ArkClaw, AutoClaw, QClaw, Genspark Claw, and with them Kimi Work, Tencent WorkBuddy and NetEase LobsterAI; their test runs are in `git log -- docs/`.

### Cindy (XD Inc.)

Recorded 2026-11-19, after a colleague of Max's said it looks much like Dou; its code was read on 2026-10-28 (`~/AI/Research/Repos/2026-10-28-cindy-读仓库/README.md`). An open-source local-first agent: Electron desktop, Expo phone app, tasks from Feishu and Slack, scheduled automations.

- It wraps existing harnesses (Claude Code, Codex, Pi). Dou is its own agent loop (Max, 2026-11-17: "不只是给 Codex 套个飞书入口").
- It is built for many users, with accounts and memory synced through Cindy's service. Dou is one person, one Dou, with `~/AI` as its only memory.
- Its phone reaches the computer through Cindy's authenticated relay; Dou has [its own](relay.md).
- Worth taking: while a task runs the screen shows its latest real activity, and when done the steps fold away; an approval says what will be done, why, and how far the permission reaches.
- Gmail (read 2026-11-29): its own Google Desktop client in official builds, preparing Google's review scope by scope.

### Linger (SimplexAI)

Recorded 2026-11-20 from an article Max shared. "Your personal agent, on your own computer", for macOS, Windows and Linux; a shared server lets several computers use one Linger.

- Like Dou: one resident agent; long work goes to the background while chat stays free.
- It drives existing runtimes (Claude Code, Codex, Pi) and builds agent teams. Dou is its own loop.
- Its memory is extracted for you: a nightly wiki from mail, chats and meetings, and a pass that rewrites its own rules. Dou's memory is `~/AI`, notes Max keeps in Git, quoted by line. That is the arrangement Max left Hermes over.
- It watches mail, calendar and Slack and operates the user's apps and browser. Possible directions for Dou: calendar watches, and a nightly pass proposing settled-but-unwritten facts for the notes ([super-agent](super-agent.md)).
- Gmail (read 2026-11-29): through Composio's hosted sign-in; mail passes Composio's servers.

### Today (此间无限)

Recorded 2026-12-15 (Max: "还有 cindy today.ai 之类的呢") from press and its homepage; untried, and its blog posts returned 404. Made by 齐俊元 (Qi Junyuan), who founded Teambition and was later Feishu's VP of product and head of 豆包 on PC, left ByteDance in 2025-11 and founded the company (上海此间无限 / 汇翮智能) in 2026-03; over $200M raised by 2026-10 (IDG, Tencent, 5Y, Ant, Sequoia China, Transsion). Global public beta 2026-09-08, China 2026-09-24; Mac, Windows, Linux, iOS (Android per one report); basic tier free.

- Closest to Dou in shape: "单一长对话，界面左侧只有一个对话页，看不到会话列表"; each request becomes a task running in the background, listed in a 任务 panel beside the conversation, each with the plan it wrote for itself ([极客公园 via 智源](https://hub.baai.ac.cn/view/58389)).
- Memory ("Living Memory") keeps people, projects, preferences, goals and unfinished things, and the user can view, change or delete it; no source for a memory or citation in answers is documented, and reviewers found its summaries of them partly wrong. Dou's memory is `~/AI`, quoted by line.
- Initiative: morning and evening briefs, and messages when mail arrives, the calendar changes or a task moves; mostly in its panel and briefs rather than notifications.
- Entrances: its own apps plus mail, Feishu, DingTalk, Tencent Docs (Gmail, Calendar, Notion, Slack abroad); WeChat partly, reports disagree. Where it runs (cloud computer or the user's machine) is not stated.
- A hands-on review: "轻任务处理过重、关键步骤处理过轻" (a copy request became an hour-long web-page task; confident wrong install steps) ([accesspath](https://accesspath.com/software/ai-today-mv0rq2qnt38y)).

### naiwa

Read 2026-12-08 (`~/AI/Projects/Dou/2026-12-08-naiwa-读仓库/README.md`, commit `b7fbe16`): a friend of Max's open-source, multi-user Muse. A routing chat agent per user (a Durable Object) delegates long work to background workflows that can open a throwaway cloud computer (E2B and Chrome); memory is cards in a database tidied nightly ("dreaming"); every write asks for approval.

- Its shape is mostly what Dou rules out: routing then delegating (dropped by Dou on 2026-11-18), a clear-conversation menu item, an input box per task, a card for every write, memories without sources.
- Worth taking, recorded in that note: evals with expected tool calls and repeats, background tasks saved step by step so a restart resumes mid-task, one place that wraps all third-party content as untrusted.

### Gemini agent

Recorded 2026-12-15 from Google's [post](https://blog.google/innovation-and-ai/products/gemini-app/new-gemini-agent/), [help page](https://support.google.com/gemini/answer/19051148?hl=en&co=GENIE.Platform%3DDesktop) and [release notes](https://gemini.google/release-notes/) (Max: "google 今天也推出了 personal agent 好像？"); untried, and not offered in China. Launched 2026-12-14 as an Agent tab in the Gemini app (phone, web, Mac, Windows), free with limits for personal accounts aged 18+ in the US, Canada, Australia and South Korea; work and school accounts excluded. Separate from Gemini Spark, the 24/7 agent for AI Ultra in the US since 2026-05; no page says how the two relate.

- Conversation: "One ongoing thread that remembers where you left off", with background subtasks inside it (up to 15 at once); messages can be sent back to back and a reply can quote one answer. Ordinary chats still open a thread per topic, and "Over time, Chat and Tasks will come together there too". The whole agent history can be deleted and a new one started.
- Initiative: a morning rundown (weather, Gmail and Calendar clashes, priorities), background checks during the day (flight delays, an unpaid invoice, a double booking), up to five commitments followed to the end; muted in plain words ("Don't send me updates about package deliveries"); arrives in the thread or by text, never both.
- Acting: Gmail, Calendar and Drive without setup; web work in Google Cloud VMs whose browser can be watched and taken over; calls businesses (US, Canada, Australia), pays with Google Pay (US). Each send, calendar change or site action asks Don't allow, Allow once or Always allow.
- Memory: "remembers where you left off" when Memory is on; what it keeps, whether it can be seen or edited, and any citation in answers are not documented.
- For Dou: the third large company, after Muse and dot, to settle on one ongoing conversation with tasks inside it and an assistant that speaks first. Its "Always allow" for sends is a standing permission Dou does not have yet (Max, 2026-12-15: "也可以加"), and nothing it remembers is shown as a source.

### Muse, dot and Cue

Compared 2026-12-14 from their own pages (Max: "来看看 muse dot 和 cue"); none was used. Cue's site `cue.im` did not open, so its memory and initiative are unknown.

| | Meta Muse | ChatGPT dot | Manus Cue |
| --- | --- | --- | --- |
| How many per person | One | One | A team of agents dividing work in a group chat |
| Where you talk to it | Muse app, web, WhatsApp; glasses announced | ChatGPT apps, Slack, iMessage/RCS (Pro in the US, Canada, Mexico, beta), its own mailbox; you can call it, it cannot call you | Its own app (web, desktop, phone); it answers calls for you and leaves a summary |
| Conversation | Not documented | One main conversation, a thread per task; a task does not see the whole conversation | The agents' group chat; you set direction and decide |
| Memory | Remembers details mentioned once; "forget it" forgets | ChatGPT's memory plus what it learns and reads from connected apps; single memories cannot be seen, edited or deleted | Not documented |
| Initiative | Suggests, and comes back on a change or for approval | Background read-only research, scheduled reminders, mails you | Not documented |
| Background work | A dedicated cloud computer per person (Muse Secure VM) that keeps going with the app closed, with a full record of what it did and plans | Its own cloud computer; a stuck task waits for you; its browser can be watched and taken over | A computer per agent |
| Its own identity | A Muse email address; pays with Stripe Link single-use cards | Its own `@dotmail.com` address, fixed once set | Its own email, phone number and wallet per agent |
| Outside actions | A separate agent, Sentinel, gates the network; asks before sending or paying | Three tiers: the most sensitive (passwords, transfers) only by you, deletions asked each time, recurring messages pre-approved; one approved send is not a standing one; user rules | Pays within a budget you set |
| Where connections are managed | Connected in the conversation, managed in Settings → Connectors | Customize → Plugins | Not documented |
| Price and reach | Mostly free plus a subscription; US 2026-09-08, Singapore 10-27, EU 12-07 | In Plus and Pro, EU, UK and Switzerland included; business plans billed from 2027-01-14 | Invite code, free; iOS in review |

For Dou (discussion, nothing decided):

- Muse and dot have reached Dou's direction: one agent per person, running in the cloud, working with the app closed, keeping a record of what it did. dot's main conversation with a thread per task is Dou's conversation with task threads (Max, 2026-12-14: "这个观点和我们的还挺像的").
- Memory is the widest difference: dot's cannot be seen or edited, Muse's only told to forget. Dou's is `~/AI`, quoted by line, corrected by a commit and undone by Git, which is why Max left Hermes.
- An identity of its own (an address, a number, a card) is what Dou lacks; Dou sends only as Max's Gmail, each message approved.
- Cue's team of agents in a group chat is the shape Dou rules out: one person, one Dou.

## References that are not competitors

- **Paseo** (https://paseo.sh): runs coding agents from a phone. Its pairing is the model for Dou's: the computer shows a QR code carrying its public key, the phone scans it, and an optional end-to-end-encrypted relay (NaCl box; the relay sees only addresses, timing and sizes) reaches the computer without opening a port (read 2026-11-19).
- **Feishu Minutes**: clicking transcript text seeks the recording; the reference for linking spoken words to their source.
