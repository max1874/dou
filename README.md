<h1 align="center">Dou</h1>

<p align="center"><strong>Your own personal AI agent.</strong><br>
Keep chatting while Dou works in the background.</p>

<p align="center">
  <code>TypeScript</code> · <code>Node.js</code>
</p>

---

Dou keeps the conversation moving while it works on separate tasks. Today, you can run it from your terminal and ask it to look things up in your local files. It posts the answer when it’s ready, with the quoted source lines and the paths it actually read.

```text
$ cd ~/AI && dou

You › What shortcut did I set for opening Raycast?
Dou #1 · Looking it up in the background. You can keep chatting.

You › While you look that up, tell me a sea otter joke.
Dou › Why did the otter hold on to its shells? Those were its savings.

Dou #1 · Done
Press ⌘ twice.
Source Guides/Keyboard Shortcuts.md:13 “Open Raycast: press ⌘ twice”
Files read: AGENTS.md → INDEX.md → Guides/INDEX.md → Guides/Keyboard Shortcuts.md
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

| Command | What it does |
| --- | --- |
| `/tasks` | Show recent tasks and their status. |
| `/show 1` | Show the saved result or current progress for task #1. |
| `/stop 1` | Cancel task #1. |
| `/new` | Start a fresh conversation while existing tasks continue. |
| `/quit` | Disconnect and leave outstanding tasks running. |

Close the terminal whenever you like. Running `dou` again in the same workspace reconnects and shows task progress and the latest result. After a Mac restart, start `dou` again with your provider settings: it reloads the chat and task state and reruns interrupted read-only lookups under their original IDs. Login does not start Dou automatically.

## How it works

```mermaid
flowchart LR
    Terminal["Terminal · dou"] -->|Local socket| Router["Background App · router"]
    Router -->|Stream replies| Terminal
    Router -->|Delegate a task| Tasks["Task manager"]
    Tasks --> Worker["Worker · independent context"]
    Worker <-->|Look up notes| Workspace["Local files"]
    Worker -->|Answer and source paths| Tasks
    Tasks -->|Post result| Terminal
```

The **router** keeps recent dialogue and decides whether to reply or delegate. It always has the workspace's root `AGENTS.md` and `INDEX.md`, so it knows you and what your notes hold, and it can look back at earlier tasks. Each **worker** is an agent loop with your message, the router's brief and its own conversation with the model. Its tools read, find, search, quote, write and edit Markdown and text files inside the workspace; it cannot run commands or reach anything else. Ask a question and it answers from your notes; say "write this down" and it edits the note your `AGENTS.md` routes that to, or creates a new one. It cannot replace a whole existing note or change an `AGENTS.md` or `CLAUDE.md`. When the workspace is a git repository, each finished task that changed notes becomes one commit, so `git revert` undoes it. Dou can run two tasks at once.

The Swift background app supervises the TypeScript service. Chat history and recent tasks are stored locally per workspace under `~/.local/state/dou`. The app restarts a crashed service. Feishu is outside the current version. The router/worker split is inspired by the [DeepSeek Super-agent prototype](https://github.com/deepseek-ai/dsh-superagent-prototype).

See [Architecture](docs/architecture.md) and [Verification](docs/verification.md) for module boundaries and acceptance scenarios.

## Model configuration

| Variable | Purpose |
| --- | --- |
| `DOU_API_KEY` | API key for your provider. Optional for localhost. |
| `DOU_BASE_URL` | Chat Completions API base URL, including `/v1` if required. Defaults to `https://api.deepseek.com`. |
| `DOU_MODEL` | Model ID. Defaults to `deepseek-flash` on the official DeepSeek endpoint. |

The service inherits provider settings when it starts. Reconnecting to an existing service requires no key. Keys are not written into workspace state. The configured provider receives recent dialogue and the workspace's root `AGENTS.md` and `INDEX.md` with every chat message, and the relevant rules, indexes, and excerpts for a lookup.

<details>
<summary>Load credentials automatically on cold start</summary>

For a workspace, install an executable at `~/.config/dou/<workspace-id>/start-host`. The ID is the first 20 hex characters of the SHA-256 hash of the workspace's canonical absolute path, also used in its state directory. The launcher receives the host executable and its arguments; have your credential manager inject `DOU_API_KEY` and execute that command without printing the key. Dou only uses the launcher when no service is running and no `DOU_API_KEY`, `DOU_BASE_URL`, or `DOU_MODEL` is set.

</details>
