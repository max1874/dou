<h1 align="center">Dou</h1>

<p align="center"><strong>Your own personal AI agent.</strong><br>
It reads and writes your notes, and keeps talking while long work runs in the background.</p>

<p align="center">
  <code>TypeScript</code> · <code>Node.js</code>
</p>

---

Dou is an agent that lives in your notes. Run it from your terminal, ask about anything your notes hold or tell it to write something down; it looks things up with its own tools, answers with the quoted source lines, and commits what it changes. Work that runs long moves to the background, and you keep talking.

```text
$ cd ~/AI && dou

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

<sub>Illustrative session. Terminal labels are translated for this example.</sub>

## Quick start

On macOS, Dou needs **Node.js 22.18+ or 24+** and the Swift compiler. From the repository checkout, install the terminal command and its background app:

```sh
./bin/install-macos
```

With `~/.local/bin` on your `PATH`, set `DOU_API_KEY` in your environment for DeepSeek Flash and open your workspace:

```sh
cd ~/AI && dou
```

The workspace needs an `AGENTS.md` and an `INDEX.md` at its root. A task follows the relevant directory index and quotes the source note. Dou finds each quotation in the note itself and shows that line number instead of trusting one the model wrote.

## In the terminal

Type a message and Dou answers in place, showing each tool step as it goes. Anything still running after 30 seconds moves to the background on its own and reports back when done; meanwhile you can keep talking.

| Command | What it does |
| --- | --- |
| `/bg` | Move what Dou is doing now to the background. |
| Ctrl+C | Stop what Dou is doing now. |
| `/tasks` | Show background tasks and their status. |
| `/show 1` | Show the saved result or current progress for task #1. |
| `/stop 1` | Cancel task #1. |
| `/trace` or `/trace 1` | Show each model call and tool call of the latest task, or of task #1, with timings and tokens. |
| `/new` | Start a fresh conversation while background tasks continue. |
| `/quit` | Disconnect and leave outstanding tasks running. |

Close the terminal whenever you like. Running `dou` again in the same workspace reconnects and shows task progress and the latest result. After a Mac restart, start `dou` again with your provider settings: it reloads the chat and task state and reruns interrupted tasks that changed nothing under their original numbers. Login does not start Dou automatically.

## How it works

```mermaid
flowchart LR
    Terminal["Terminal · dou"] -->|Local socket| Agent["Background App · agent"]
    Agent -->|Stream replies and tool steps| Terminal
    Agent <-->|read, locate, grep, cite, write, edit| Workspace["Local files"]
    Agent -->|After 30 s or /bg| Background["Background tasks"]
    Background -->|Post result| Terminal
```

One **agent** handles the conversation. It always has the workspace's root `AGENTS.md` and `INDEX.md`, so it knows you and what your notes hold, and it remembers recent turns, including what background tasks came back with. Its tools read, find, search, quote, write and edit Markdown and text files inside the workspace, and on DeepSeek it can also search the web and open pages, citing them; it cannot run commands or reach anything else. Ask a question and it answers from your notes; say "write this down" and it edits the note your `AGENTS.md` routes that to, or creates a new one. It cannot replace a whole existing note or change an `AGENTS.md` or `CLAUDE.md`. When the workspace is a git repository, each finished task that changed notes becomes one commit, so `git revert` undoes it.

The Swift background app supervises the TypeScript service. Chat history, recent tasks and a two-week trace of every model and tool call are stored locally per workspace under `~/.local/state/dou`. The app restarts a crashed service. On the Mac mini a second Dou serves the same notes on Feishu; see [Feishu on the Mac mini](#feishu-on-the-mac-mini). Background tasks are adapted from the [DeepSeek Super-agent prototype](https://github.com/deepseek-ai/dsh-superagent-prototype).

See [Architecture](docs/architecture.md) and [Verification](docs/verification.md) for module boundaries and acceptance scenarios.

## Model configuration

| Variable | Purpose |
| --- | --- |
| `DOU_API_KEY` | API key for your provider. Optional for localhost. |
| `DOU_BASE_URL` | Chat Completions API base URL, including `/v1` if required. Defaults to `https://api.deepseek.com`. |
| `DOU_MODEL` | Model ID. Defaults to `deepseek-flash` on the official DeepSeek endpoint. |

The service inherits provider settings when it starts. Reconnecting to an existing service requires no key. Keys are not written into workspace state. The configured provider receives recent dialogue and the workspace's root `AGENTS.md` and `INDEX.md` with every message, and the notes and excerpts the agent reads.

<details>
<summary>Load credentials automatically on cold start</summary>

For a workspace, install an executable at `~/.config/dou/<workspace-id>/start-host`. The ID is the first 20 hex characters of the SHA-256 hash of the workspace's canonical absolute path, also used in its state directory. The launcher receives the host executable and its arguments; have your credential manager inject `DOU_API_KEY` and execute that command without printing the key. Dou only uses the launcher when no service is running and no `DOU_API_KEY`, `DOU_BASE_URL`, or `DOU_MODEL` is set.

</details>

## Feishu

The same Dou answers private messages to a Feishu bot, in the same conversation as the terminal: there is one Dou per person, and Feishu is another way in. Run it on an always-on Mac. When the notes are a git clone with a remote, each task first pulls what was committed elsewhere, and each commit is pushed. Only text messages from the users listed in `DOU_FEISHU_USERS` are taken; the bot marks a message it took with a reaction and replies once with the whole answer. The terminal commands work as text, and `/stop N` replaces Ctrl+C.

To set it up, create a Feishu self-built app with the bot capability and these permissions: `im:message.p2p_msg:readonly`, `im:message:send_as_bot` and `im:message.reactions:write_only`. Then, on the Mac mini, clone the notes and this repository, and write `~/.config/dou/<workspace-id>/env` (mode 600):

```sh
DOU_BASE_URL=https://api.deepseek.com
DOU_MODEL=deepseek-flash
DOU_API_KEY=…
DOU_FEISHU_APP_ID=cli_…
DOU_FEISHU_APP_SECRET=…
DOU_FEISHU_USERS=ou_…
```

Run `./bin/install-macos --autostart ~/AI`. It installs Dou, writes a launcher that reads that file, makes Dou Host.app a login item and restarts it. Then, under the app's events, choose the long connection and subscribe to `im.message.receive_v1`; Feishu checks that Dou is connected when this is saved. A message from someone not on the list is logged with their open ID in `~/.local/state/dou/<workspace-id>/host.log`, which is how to find yours.
