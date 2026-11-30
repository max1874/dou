# Dou's apps

Status: macOS and iPhone apps built (Max, 2026-11-19: "手机 APP 也要一起开发；swift 原生；你可以开 subagent 并行"); the macOS app runs on the Mac mini; the iPhone app is not on Max's phone yet; the Android app is being built ("安卓原生的 app 也做一下").

## What they are

Windows onto Max's one Dou, which runs on the Mac mini (`AGENTS.md`). They own nothing: the conversation, tasks, schedule and notes stay in the service. The Apple apps are native Swift and share the `DouKit` package (`packages/apple-client`); the Android app is native Kotlin. All and show the one conversation whichever entrance a message came from: the app, Feishu, the terminal, or a scheduled job.

- **macOS app** (`clients/mac`): the primary runs its embedded service, the paired secondary opens that same conversation. Both have a rail, the conversation and an inspector for a job or a note. The primary keeps a menu-bar item when its window closes.
- **iPhone app** (`clients/ios`): the same conversation in a phone layout; scheduled jobs as a list, each job and each note as a sheet.
- **Android app** (`clients/android`): Kotlin and Jetpack Compose, the same screens as the iPhone app; checked on Max's own phone over wireless adb (no emulator on Max's machines).
- Development and acceptance happen on Max's Mac against a throwaway service (test notes, stand-in or live model); the Mac mini is production (Max, 2026-11-19: "macmini 你当作最后的 prod 环境就好了").

## The service's app interface

`src/apps.ts`. When `DOU_HTTP` is set (`host:port`), the service also listens for HTTP there; the terminal keeps its local socket. On the Mac mini it is `0.0.0.0:<port>` so the iPhone reaches it on the home network.

- **Auth**: every request carries `Authorization: Bearer <token>`. The service keeps the token in `<state>/app.json` (`{ address, token, pairing }`, mode 600; `<state>` is `~/.local/state/dou/<workspace id>`). The macOS app on the same machine reads that file; a phone is paired once with the `pairing` link and keeps it in the keychain or keystore. On the home network the token travels in clear over HTTP; through the relay it is inside the end-to-end encrypted channel ([relay](relay.md)).
- `GET /v1/snapshot` → `{ feishu, model, items }`: whether the Feishu entrance is on, the model's name (`deepseek-flash`), and the conversation, oldest first. It holds 40 recent tasks per topic, older tasks still running or awaiting delivery, and 40 recent notices.
- `GET /v1/history` pages and searches live and archived conversation items. Newly archived tasks keep the same ID, original time, text, status, entrance and verified sources. Old transcript-only entries remain readable.
- `GET /v1/events` → Server-Sent Events: `item` (one item, whole, whenever it changes), `text` (`{ task, text }`, the next piece of a reply being written) and `schedule` (the schedule, whole, whenever it may have changed: a task or an app changed the note, a job fired, the note was edited by hand), with a comment every 25 s. A client that reconnects fetches the snapshot and the schedule again.
- `POST /v1/messages` accepts `{ text, images?, files?, topic?, after? }` and returns the new task number in `{ task }`. A client sends the ID of the last item visible in its composer’s view as `after` if that item is a finished task. It sends an empty string after a notice, an active task or an empty view. The main conversation includes tasks from every channel. A channel composer shows that channel’s tasks. The primary compares this ID with its current view before interpreting a short reply to a draft.
- `images` are base64 JPEG, PNG, GIF, WebP or HEIC, up to 9. The body may occupy up to 12 MiB in one relay frame. Send photos scaled down to about 2048 px on the long side. Dou redraws each as a JPEG of about 2.5 megapixels. Each attachment in `files` has a `name` and base64 `data`. The service keeps it in the inbox and gives the model its name, path and extracted text, as on Feishu. Attachments may accompany an empty `text`.
- `POST /v1/tasks/<n>/retry` returns `{ task }`. The primary reads the eligible failed task, reuses its words and channel, and starts it again. Only fresh user input can authorize a pending proposal.
- `GET /v1/image?name=<name>` → `{ url }`, an image a task carries, as a JPEG `data:` URL.
- `POST /v1/tasks/<n>/stop` → `{ ok }`.
- `POST /v1/tasks/<n>/undo` → `{ ok }`: reverts the task's commit with a new commit (pushed like any other). Refused when a later change touched the same lines; nothing changes then. The conversation's memory records the undo.
- `POST /v1/jobs/<key>/pause | resume | delete` → `{ ok }`: the program marks the job's line `（停）`, unmarks it, or removes it, and commits that alone; the change appears in the conversation as an app notice and in the agent's memory. `POST /v1/jobs/<key>/run` sends the job now, marked （试跑）; refused when Feishu is off. A job's time and text are changed by asking Dou (Max, 2026-11-19, mockup v2).
- `GET /v1/schedule` → `{ sends, errors, jobs: [{ key, line, when, action, text, paused, next, fired, runs }] }`: `sends` is whether this Dou sends jobs (its Feishu is on); `runs` the latest ten runs `{ at, due, test? }`; times are ms since the epoch or null.
- `GET /v1/note?path=<path>` → `{ path, text }`, a whole note, for showing a cited line in place. Only Markdown and text notes inside the workspace, the same paths the agent's tools may read.
- A refused request answers `{ error }` with status 400 (401 without the token, 404 for an unknown route).

An **item** is one entry of the conversation, with these fields always present: `{ id, task, kind, entrance, at, prompt, status, text, steps, citations, changes, commit, background, events, undoable, retryable, took, images, files }`.

Some released apps identify a source card by its path and line. The `citations` field keeps the first verified excerpt from each line for those apps. When a line has multiple excerpts, `sourceExcerpts` carries the full ordered list in the same format. Clients display `sourceExcerpts` when present and otherwise use `citations`. This applies to live updates, snapshots and archived answers.

A citation records the path, line and exact quotation at the time of the answer. When someone opens it, the app looks for the quotation in the current note. It marks the line only if exactly one line contains those words, even if the line moved. If the wording changed, occurs on several lines, or the note cannot be opened, the reader shows the original quotation and explains why it could not locate one current line. Schedule entries still link directly to their numbered line.

- `id` is a string unique in the conversation; `task` is the task number, or null for a notice.
- `kind` is `task` (a message Dou works on) or `notice`: a scheduled `发` message that was sent or a warning about the schedule note (entrance `schedule`), or what Dou found wrong on its own, such as notes changed and not committed (entrance `schedule` too, until the apps have a label for it), or a job paused, resumed or deleted from an app (entrance `app`).
- `entrance` is where it came from: `app`, `feishu`, `terminal` or `schedule`.
- `status` is 排队中, 进行中, 已完成, 已停止 or 未完成. A task `进行中` with `background` false is the one in the conversation now.
- `text` is the reply so far, or the reason it did not finish; `steps` the tool steps of the current attempt (`{ name, subject }`); `citations` `{ path, line, quote }`; `changes` the notes it changed; `commit` what became of them in git; `events` what the changes did, as event lines ("已加定时任务 · 每月 5 日 08:00 · …"); `undoable` whether the changes can still be undone; `retryable` whether sending the same words again is safe (it stopped before changing or sending anything, and had no images or quote); `took` the last attempt's milliseconds, or null; `images` the names of the images sent with the message; `files` `{ name, size }`, the files sent with it; `links` `{ url, title }`, the web pages the answer cites; `quote` the Feishu message this one replies to, `{ from: "dou" | "user", text, images }` (its images lead `images`), or null. Steps of the model's own web search are named 搜索, 打开 and 查找.

## Look

Mockup v2, agreed by Max on 2026-11-19 ("可以，不错"): `~/AI/Artifacts/Dou/UI/08-v2-Mac.png`, `09-v2-手机.png`, from `~/AI/Artifacts/Dou/UI/Mockups/dou-v2.html` (`?d=mac|iphone|android&t=light|dark&s=conv|think|routine`). One Dou and one conversation, after Grok Bot and Meta's Muse ("personal agent 就没有多 chat 的概念了，我还是给偏向 grok bot，muse"); the Feishu avatar is the product's logo and app icon ("飞书的头像就是我们的产品logo/icon"). Each screen of each app is accepted only beside its mockup in one image: v1 was built from DESIGN.md's words and reviewed against them, and drifted far from the mockup unnoticed.

## Away from home

Through the relay ([relay](relay.md)), since 2026-11-19: the apps try the home address first and use the relay when it does not answer. Before that, and still working for the iPhone, through Surge Ponte (Max, 2026-11-19: "用 surge ponte 就行"). Max's Surge profile already sends the home subnet to the Mac mini: policy `🏠 Home = subnet, default = DEVICE:MACMINI, "ROUTER:10.0.0.1" = DIRECT` and rule `IP-CIDR, 10.0.0.0/24, "🏠 Home"`. So an app keeps one address, `http://10.0.0.2:8686`, at home and away: at home it goes direct, away Surge carries it over Ponte. On 2026-11-19 this Mac, away from home on 192.168.110.0/24, reached the mini's Dou that way (route to 10.0.0.2 via Surge's tunnel, port 8686 open). The iPhone needs Surge running with the same rule. Surge has no Android version, so the Android app reaches Dou only on the home Wi-Fi until another way is chosen.

## Building and deploying

- Development: `node scripts/dev-service.ts <port> <dir> [host]` runs the real service with a seeded conversation and a stand-in model; the macOS app takes `DOU_ACCOUNT_FILE=<printed app.json>`, the iPhone app `SIMCTL_CHILD_DOU_ADDRESS`/`SIMCTL_CHILD_DOU_TOKEN` (Debug), on the resident simulator `Dou`.
- The Mac mini's service has `DOU_HTTP=0.0.0.0:8686` in its env file. Its background app is `~/Applications/Dou Host.app`; `Dou.app` is the window app.
- Build on a Mac with Xcode using `xcodebuild -project clients/mac/DouMac.xcodeproj -scheme DouMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath <dd> build`. The result is `<dd>/Build/Products/Release/Dou.app`. The build fetches pinned Node and Git distributions and the locked production dependencies. The installed app runs without Xcode, npm or a system Git installation. The local build is signed ad hoc.
- To upgrade the split installation, install the app at its final path. When its existing service is idle with all deliveries complete, reopen the app and switch the supervisor. It keeps the original workspace, state directory and credential launcher. If macOS has yet to allow the new login item, the old login item can start the embedded Core. The original launcher configuration is backed up. To roll back, restore the previous application bundle and run `bin/install-macos --restore-primary` on that primary.
- The iPhone app reaches Max's phone through TestFlight: `asc testflight dou` (the pipeline in `~/Projects/Repo/apple-developer`, run from a clean, pushed `main`) archives `clients/ios` with `clients/ios/ExportOptions.plist`, uploads it, and waits until it is processed. `CURRENT_PROJECT_VERSION` must go up for each upload of the same `MARKETING_VERSION`.
- A phone is paired from the macOS app on the Mac mini: Dou → 连接其他设备… shows the pairing link as a QR code (and 拷贝链接), so the token never passes through a chat. The service writes the link when `DOU_RELAY` (the relay's `wss://` URL) and `DOU_LAN` (the home address phones try first) are set.
- Development with a relay: `PORT=<p> node relay/server.ts`, then `DOU_RELAY=ws://127.0.0.1:<p> node scripts/dev-service.ts …`; its `app.json` then has a `pairing` link. An iPhone simulator opens one with `xcrun simctl openurl <udid> 'dou://pair?…'`.
