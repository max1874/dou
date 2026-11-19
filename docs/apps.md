# Dou's apps

Status: being built (Max, 2026-11-19: "手机 APP 也要一起开发；swift 原生；你可以开 subagent 并行").

## What they are

Windows onto Max's one Dou, which runs on the Mac mini (`AGENTS.md`). They own nothing: the conversation, tasks, schedule and notes stay in the service. Both are native Swift, share the `DouKit` package, and show the one conversation whichever entrance a message came from: the app, Feishu, the terminal, or a scheduled job.

- **macOS app** (`apple/DouMac`): runs on the Mac mini, which Max uses through Screen Sharing. Layout and look: `DESIGN.md` (option B, three panes).
- **iPhone app** (`apple/DouPhone`): the same conversation in a phone layout: conversation list and chat, the inspector as a sheet, scheduled jobs as their own screen.
- Development and acceptance happen on Max's Mac against a throwaway service (test notes, stand-in or live model); the Mac mini is production (Max, 2026-11-19: "macmini 你当作最后的 prod 环境就好了").

## The service's app interface

`src/apps.ts`. When `DOU_HTTP` is set (`host:port`), the service also listens for HTTP there; the terminal keeps its local socket. On the Mac mini it is `0.0.0.0:<port>` so the iPhone reaches it on the home network.

- **Auth**: every request carries `Authorization: Bearer <token>`. The service keeps the token in `<state>/app.json` (`{ address, token }`, mode 600; `<state>` is `~/.local/state/dou/<workspace id>`). The macOS app on the same machine reads that file; the iPhone is given the address and token once and keeps them in the keychain. The token travels in clear on the home network until outside access is settled (below).
- `GET /v1/snapshot` → `{ feishu, items }`: whether the Feishu entrance is on, and the conversation, oldest first. It holds the 20 most recent tasks and 20 most recent scheduled messages.
- `GET /v1/events` → Server-Sent Events: `item` (one item, whole, whenever it changes) and `text` (`{ task, text }`, the next piece of a reply being written), with a comment every 25 s. A client that reconnects fetches the snapshot again.
- `POST /v1/messages` `{ text }` → `{ task }`, the number of the task it became, or `{ reply }` for a `/command` (the terminal's commands).
- `POST /v1/tasks/<n>/stop`, `POST /v1/tasks/<n>/background` → `{ ok }`.
- `GET /v1/schedule` → `{ sends, errors, jobs: [{ key, line, when, action, text, paused, next, fired }] }`: `sends` is whether this Dou sends jobs (its Feishu is on); times are ms since the epoch or null.
- `GET /v1/note?path=<path>` → `{ path, text }`, a whole note, for showing a cited line in place. Only Markdown and text notes inside the workspace, the same paths the agent's tools may read.
- A refused request answers `{ error }` with status 400 (401 without the token, 404 for an unknown route).

An **item** is one entry of the conversation, every field always present: `{ id, task, kind, entrance, at, prompt, status, text, steps, citations, changes, commit, background }`.

- `id` is a string unique in the conversation; `task` is the task number, or null for a notice.
- `kind` is `task` (a message Dou works on) or `notice` (a scheduled `发` message that was sent, or a warning about the schedule note).
- `entrance` is where it came from: `app`, `feishu`, `terminal` or `schedule`.
- `status` is 排队中, 进行中, 已完成, 已停止 or 未完成. A task `进行中` with `background` false is the one in the conversation now.
- `text` is the reply so far, or the reason it did not finish; `steps` the tool steps of the current attempt (`{ name, subject }`); `citations` `{ path, line, quote }`; `changes` the notes it changed; `commit` what became of them in git.

Not in the first version, each needing its own rule first: undoing a change from the app (a `git revert` the service would run), editing a scheduled job from its inspector (today it is edited through the conversation), and reaching the Mac mini from outside home (Max to choose: Surge Ponte, Tailscale, a Cloudflare tunnel, or home only).
