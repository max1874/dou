<h1 align="center">Dou</h1>

<p align="center"><strong>Your own personal AI agent.</strong><br>
It reads and writes your notes, and keeps talking while long work runs in the background.</p>

<p align="center">
  <code>TypeScript</code> · <code>Node.js</code>
</p>

---

Dou is an agent that lives in your notes. Talk to it from its Mac, iPhone or Android app, or from Feishu; ask about anything your notes hold or tell it to write something down; it looks things up with its own tools, answers with the quoted source lines, and commits what it changes. Work that runs long moves to the background, and you keep talking.

```text
You › What shortcut did I set for opening Raycast?
Dou › 
  · grep Raycast
  · read Guides/Keyboard Shortcuts.md
Press ⌘ twice.
Source Guides/Keyboard Shortcuts.md:13 “Open Raycast: press ⌘ twice”

You › Write down that screenshots use CleanShot.
Dou › 
  · read Decisions.md
  · edit Decisions.md
Added it to Decisions.md.
Changed: Decisions.md · committed 4f2a9c1
```

<sub>Illustrative conversation. Labels are translated for this example.</sub>

## Quick start

Open `Dou.app` on the Mac that will keep your notes. Choose **在这台 Mac 上运行 Dou**, select a writable notes folder, and enter your DeepSeek API key. The app includes Node and Git. It stores the key in the Mac's login keychain. For a folder without Git history, it saves the original Markdown and text notes in a local commit before Dou can change them. If Git needs an author, enter your name and email in the form. [Build the Mac app](docs/apps.md#building-and-deploying)

If your notes live inside a larger Git repository, select just the notes folder. Dou commits corrections and their undo to that folder's paths in the existing repository. You handle pulls and pushes for the repository.

Ask a question whose answer is in your notes. Dou shows the filename, line number and original quotation. `Me/关于我.md` tells it who you are, and `INDEX.md` guides its search and where it records decisions.

If the model provider rejects your key, open **Dou → 设置…** on the Mac where you first entered it. Beside **模型密钥** choose **更换**, enter the replacement and choose **保存**. Dou restarts with the new key; as after any restart, a task interrupted before it changed anything starts again. If the failed question offers **再试一次**, you can retry it in the same conversation.

To add another Mac, choose **连接已有的 Dou** there. In the primary Mac's Dou menu, **连接其他设备…** shows a pairing link and a QR code for phones. Every paired device reaches the same conversation and notes.

To use Gmail, open **插件 → 邮件** on the primary Mac. On first setup you can import your own Google Desktop app JSON file and authorize the account in your browser. The same mailbox is then available through Dou's other entrances. [Connect your own Gmail account](docs/plugins.md#connect-your-own-gmail-account)

For new-mail reminders, tell Dou which connected mailbox to watch. Each new message's sender and subject then appear in the conversation until you ask Dou to pause. [New mail](docs/plugins.md#new-mail)

## In a conversation

Type a message and Dou answers in place, showing its tool steps. A task still running when you send another message moves to the background, and the new message starts at once beside it, up to five tasks in the background; a scheduled job that came due meanwhile waits for your message. On Feishu, a photo or file and its caption sent within ten seconds count as one message. Ask what Dou is doing, or tell it to stop something, in plain words, or stop a task from its thread in the app.

Close the app whenever you like: the work keeps running on the primary Mac, and reopening any app shows task progress and the latest result. The primary app registers as a login item and restores interrupted tasks under their original numbers. If macOS requires approval, Dou's settings explain how to allow the login item.

## How it works

```mermaid
flowchart LR
    Apps["Apps · Mac, iPhone, Android, Feishu"] -->|HTTP, relay or Feishu| Agent["Background App · agent"]
    Agent -->|Stream replies and tool steps| Apps
    Agent <-->|read, locate, grep, cite, write, edit| Workspace["Local files"]
    Agent -->|A new message| Background["Background tasks"]
    Background -->|Post result| Apps
```

One agent handles the conversation. It reads the workspace's instructions and index when available. It keeps recent turns in context and can look up older ones. Its tools read, search, quote and edit notes. The built-in harness also supports web search and controlled local commands. Ask about your notes and Dou cites the source. Say “write this down” and Dou edits the note your workspace routes it to. Instructions for other agents are protected from edits. In a git workspace each finished task that changed notes becomes one commit.

The Swift background app on the primary Mac supervises the TypeScript service and restarts it after a crash. Conversation history, recent tasks and two weeks of model and tool traces live under `~/.local/state/dou` on that Mac. Feishu connects directly to the same service. [Feishu setup](#feishu) · [Super-agent design](docs/super-agent.md)

See [Architecture](docs/architecture.md) and [Verification](docs/verification.md) for module boundaries and acceptance scenarios.

## Model configuration

| Variable | Purpose |
| --- | --- |
| `DOU_API_KEY` | API key for your provider. Optional for localhost. |
| `DOU_BASE_URL` | Chat Completions API base URL, including `/v1` if required. Defaults to `https://api.deepseek.com`. |
| `DOU_MODEL` | Model ID. Defaults to `deepseek-flash` on the official DeepSeek endpoint. |

The service inherits provider settings when it starts. Reconnecting to an existing service requires no key. Keys are not written into workspace state. The configured provider receives recent dialogue and the workspace's `Me/关于我.md` (or `AGENTS.md` without it) and `INDEX.md` with every message, and the notes and excerpts the agent reads.

<details>
<summary>Load credentials automatically on cold start</summary>

For a workspace, install an executable at `~/.config/dou/<workspace-id>/start-host`. The ID is the first 20 hex characters of the SHA-256 hash of the workspace's canonical absolute path, also used in its state directory. The launcher receives the host executable and its arguments; have your credential manager inject `DOU_API_KEY` and execute that command without printing the key. Dou only uses the launcher when no service is running and no `DOU_API_KEY`, `DOU_BASE_URL`, or `DOU_MODEL` is set.

</details>

## Feishu

Feishu reaches the same Dou on the primary Mac. Dou accepts private messages from the users listed in `DOU_FEISHU_USERS`, including text, pictures and file attachments. A reaction acknowledges the message, and the result returns to Feishu in one reply. You can ask Dou to stop work in plain words. When the notes are a git clone with a remote, each task pulls committed updates and pushes its changes.

Existing launcher-based Feishu installations keep their settings when the desktop app takes over. The manual installation below uses a Feishu self-built app with the bot capability and the permissions `im:message.p2p_msg:readonly`, `im:message:send_as_bot` and `im:message.reactions:write_only`. Its launcher reads `~/.config/dou/<workspace-id>/env` (mode 600):

```sh
DOU_BASE_URL=https://api.deepseek.com
DOU_MODEL=deepseek-flash
DOU_API_KEY=…
DOU_FEISHU_APP_ID=cli_…
DOU_FEISHU_APP_SECRET=…
DOU_FEISHU_USERS=ou_…
```

Run `./bin/install-macos --autostart ~/AI`. It installs Dou, writes a launcher that reads that file, makes Dou Host.app a login item and restarts it. Then, under the app's events, choose the long connection and subscribe to `im.message.receive_v1`; Feishu checks that Dou is connected when this is saved. A message from someone not on the list is logged with their open ID in `~/.local/state/dou/<workspace-id>/host.log`, which is how to find yours.

## License

[MIT](LICENSE)
