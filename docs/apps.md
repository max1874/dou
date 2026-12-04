# Dou's apps

Status: macOS and iPhone apps built (Max, 2026-11-19: "手机 APP 也要一起开发；swift 原生；你可以开 subagent 并行"); the macOS app runs on the Mac mini; the iPhone app is not on Max's phone yet; the Android app is being built ("安卓原生的 app 也做一下").

## What they are

Windows onto Max's one Dou, which runs on the Mac mini (`AGENTS.md`). They own nothing: the conversation, tasks, schedule and notes stay in the service. The Apple apps are native Swift and share the `DouKit` package (`packages/apple-client`); the Android app is native Kotlin. All show the one conversation whichever entrance a message came from: the app, Feishu, the terminal, or a scheduled job.

- **macOS app** (`clients/mac`): the primary runs its embedded service, the paired secondary opens that same conversation. Both have a rail, the conversation and an inspector for a job or a note. The primary keeps a menu-bar item when its window closes.
- **iPhone app** (`clients/ios`): the same conversation in a phone layout; scheduled jobs as a list, each job and each note as a sheet.
- **Android app** (`clients/android`): Kotlin and Jetpack Compose, the same screens as the iPhone app; checked on Max's own phone over wireless adb (no emulator on Max's machines).
- Development and acceptance happen on Max's Mac against a throwaway service (test notes, stand-in or live model); the Mac mini is production (Max, 2026-11-19: "macmini 你当作最后的 prod 环境就好了").

## The service's app interface

`src/apps.ts`. When `DOU_HTTP` is set (`host:port`), the service also listens for HTTP there; the terminal keeps its local socket. On the Mac mini it is `0.0.0.0:<port>` so the iPhone reaches it on the home network.

- **Auth**: every request carries `Authorization: Bearer <token>`. The service keeps the token in `<state>/app.json` (`{ address, token, pairing }`, mode 600; `<state>` is `~/.local/state/dou/<workspace id>`). The macOS app on the same machine reads that file; a phone is paired once with the `pairing` link and keeps it in the keychain or keystore. On the home network the token travels in clear over HTTP; through the relay it is inside the end-to-end encrypted channel ([relay](relay.md)).
- `GET /v1/snapshot` → `{ feishu, model, items }`: whether the Feishu entrance is on, the model's name (`deepseek-flash`), and the conversation, oldest first: 40 recent tasks per topic, older tasks still running or awaiting delivery, and 40 recent notices.
- `GET /v1/history` pages and searches live and archived items, including attachment names and the verified quotations on the original answer. Archived tasks keep their ID, time, text, status, entrance, sources and file names and sizes. Current note text is read only when a source is opened.
- `GET /v1/events` → Server-Sent Events: `item` (one item, whole, whenever it changes), `history-item` (an archived item that changed, such as after an undo), `text` (`{ task, text }`, the next piece of a reply being written) and `schedule` (the schedule, whole, whenever it may have changed), with a comment every 25 s. A client that reconnects fetches the snapshot and the schedule again.
- `POST /v1/messages` accepts `{ text, images?, files?, topic? }` and returns `{ task }`; an `after` sent by an older app is ignored. A short reply answers a draft only when the draft is the last thing said in its topic. The main conversation includes every channel's tasks; a channel composer shows that channel's.
- `images` are base64 JPEG, PNG, GIF, WebP or HEIC, up to 9, scaled to about 2048 px on the long side; the body fits one 12 MiB relay frame. Dou redraws each as a JPEG of about 2.5 megapixels. Each of `files` has a `name` and base64 `data`; the service keeps it in the inbox and gives the model its name, path and extracted text, as on Feishu. Attachments may come with an empty `text`.
- `POST /v1/tasks/<n>/stop` → `{ ok }`. `POST /v1/tasks/<n>/retry` → `{ task }`: a failed task's words and channel, started again; only fresh user input can authorize a pending proposal.
- `POST /v1/tasks/<n>/undo` → `{ ok, item }` with the updated task, for recent and archived changes alike. A conflict with a later edit or local changes leaves the note untouched.
- `GET /v1/image?name=<name>` → `{ url }`, the JPEG the model received. It stays with the message after the task leaves recent history; repeated attachments share one stored JPEG.
- `POST /v1/jobs/<key>/pause | resume | delete` → `{ ok }`: the program marks the job's line `（停）`, unmarks it, or removes it, and commits that alone; the change appears in the conversation as an app notice and in the agent's memory. `POST /v1/jobs/<key>/run` sends the job now, marked （手动运行）; refused when Feishu is off. A job's time and text are changed by asking Dou (Max, 2026-11-19).
- `GET /v1/schedule` → `{ sends, errors, jobs: [{ key, line, when, action, name, text, paused, shown, next, fired, runs }] }`: `sends` is whether this Dou sends jobs (its Feishu is on); `when` and `text` are as written in the note, `shown: { when, text }` is what the apps show: a dated rule in words ("2024 年 3 月 16 日起每 100 天 00:00") and the text as its next message will read, placeholders filled in; `runs` the latest ten runs `{ at, due, test? }`; times are ms since the epoch or null.
- `GET /v1/note?path=<path>` → `{ path, text }`, a whole Markdown or text note inside the workspace, the same paths the agent may read. A citation can add its saved `source`, `line` and `quote`; the returned `path` then names the note found, or `unavailable` explains why none could be.
- A refused request answers `{ error }` with status 400 (401 without the token, 404 for an unknown route).

An **item** is one entry of the conversation, with these fields always present: `{ id, task, kind, entrance, at, prompt, status, text, steps, citations, changes, commit, background, events, undoable, retryable, took, images, files }`.

- `id` is a string unique in the conversation; `task` is the task number, or null for a notice.
- `kind` is `task` (a message Dou works on) or `notice`: a scheduled `发` message, a warning about the schedule note or notes changed and not committed (entrance `schedule`), a job paused, resumed or deleted from an app (entrance `app`), or new mail in a channel.
- `entrance` names the app, Feishu, terminal or scheduler; `entranceKnown: false` marks an old record with no known place, shown with its time alone.
- `status` is 排队中, 进行中, 已完成, 已停止 or 未完成. A task `进行中` with `background` false is the one in the conversation now.
- `text` is the reply so far, or the reason it did not finish. When `verbatim` is a string, show and copy it literally: the exact text a tool supplied, such as an email's addresses, links and blank lines.
- `citations` `{ path, line, quote }` holds the verified excerpts; when a line has several, `sourceExcerpts` carries the full ordered list and clients show it. Opening one marks the current line only if exactly one line holds the quotation; otherwise the reader shows the original quotation and why. Schedule entries link straight to their line.
- `steps` the tool steps of the current attempt (`{ name, subject }`; the model's web search shows as 搜索, 打开 and 查找); `changes` the notes it changed; `commit` what became of them in git; `events` what the changes did ("已加定时任务 · 每月 5 日 08:00 · …"); `undoable` whether they can still be undone; `retryable` whether sending the same words again is safe (it stopped before changing or sending anything, and had no images or quote); `took` the last attempt's milliseconds, or null.
- `images` the names of the message's images; `files` `{ name, size }`; `links` `{ url, title }`, the pages the answer cites; `words` the user's caption when the prompt holds a generated attachment count; `quote` the Feishu message this one replies to, `{ from: "dou" | "user", text, images }`, or null. Quoted images lead `images`, then the owner's new ones in sending order.

## Look

The look and the decisions behind it are in [DESIGN.md](../DESIGN.md). The colours, sizes and durations that are Dou's own live in `design/tokens.json`, and its icons in `design/icons`; `node scripts/tokens.ts` writes them out for Swift and Kotlin (icons for Swift so far). The Mac and the iPhone share their views in `DouKit/UI`; Android has the same design in Compose.

## Away from home

Through the relay ([relay](relay.md)), since 2026-11-19: the apps try the home address first and use the relay when it does not answer. The iPhone can also use Surge Ponte (Max, 2026-11-19: "用 surge ponte 就行"): Max's Surge profile sends `10.0.0.0/24` to the Mac mini, so `http://10.0.0.2:8686` works at home and away. Surge has no Android version, so Android relies on the relay away from home.

## Building and deploying

- Development: `node scripts/dev-service.ts <port> <dir> [host]` runs the real service with a seeded conversation and a stand-in model; the macOS app takes `DOU_ACCOUNT_FILE=<printed app.json>`, the iPhone app `SIMCTL_CHILD_DOU_ADDRESS`/`SIMCTL_CHILD_DOU_TOKEN` (Debug), on the resident simulator `Dou`.
- The Mac mini's service has `DOU_HTTP=0.0.0.0:8686` in its env file. Its background app is `~/Applications/Dou Host.app`; `Dou.app` is the window app.
- Build on a Mac with Xcode using `xcodebuild -project clients/mac/DouMac.xcodeproj -scheme DouMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath <dd> build`. The result is `<dd>/Build/Products/Release/Dou.app`. The build fetches pinned Node and Git distributions and the locked production dependencies; the installed app runs without Xcode, npm or a system Git. A Release build is signed with the Developer ID certificate of team `4V5KP842PK`, so the privacy permissions macOS grants Dou (Accessibility, Automation, Screen Recording) and its Keychain access follow the app to the next build. An ad hoc signature ties each grant to one build: on December 1 and 2 every deployment discarded them, and Dou could no longer drive Music. Debug builds stay ad hoc. Deploy only Release builds.
- For another Mac on macOS 26 or later, `asc notarize dou-mac --plan` shows the steps; once submission to Apple is authorized, `env -u ASC_P8 asc notarize dou-mac` builds for Apple silicon and Intel, signs with Developer ID, notarizes, and writes the stapled `build/Dou-0.1.0.dmg` and its checksum (the Apple credential comes through `open-agent-keys`). Releases go to this repository's GitHub Releases as `v<version>` at the built commit, with the DMG and its checksum (Max, 2026-12-02: kept in the private repository, so only accounts with access can download; `v0.1.0` is `cd07bba`). A new build of the same `MARKETING_VERSION` needs the version raised first.
- A Mac set up before Dou.app (the Mac mini) keeps starting through its launcher, named in `~/.config/dou/autostart.primary` or `~/.config/dou/autostart`: the app reads that file and starts its own bundled Core through the launcher, which supplies the keys from the env file. To upgrade, install the app at its final path, wait until the service is idle with all deliveries complete, then quit and reopen the app.
- The iPhone app reaches Max's phone through TestFlight: `asc testflight dou` (the pipeline in `~/Projects/Repo/apple-developer`, run from a clean, pushed `main`) archives `clients/ios` with `clients/ios/ExportOptions.plist`, uploads it, and waits until it is processed. `CURRENT_PROJECT_VERSION` must go up for each upload of the same `MARKETING_VERSION`.
- A phone is paired from the macOS app on the Mac mini: Dou → 连接其他设备… shows the pairing link as a QR code (and 拷贝链接), so the token never passes through a chat. The service writes the link when `DOU_RELAY` (the relay's `wss://` URL) and `DOU_LAN` (the home address phones try first) are set.
- Development with a relay: `PORT=<p> node relay/server.ts`, then `DOU_RELAY=ws://127.0.0.1:<p> node scripts/dev-service.ts …`; its `app.json` then has a `pairing` link. An iPhone simulator opens one with `xcrun simctl openurl <udid> 'dou://pair?…'`.
