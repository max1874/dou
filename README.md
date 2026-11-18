<h1 align="center">Dou</h1>

<p align="center"><strong>Your own personal AI agent.</strong><br>
Keep chatting while Dou works in the background.</p>

<p align="center">
  <code>TypeScript</code> · <code>Node.js</code>
</p>

---

Dou keeps the conversation moving while it works on separate tasks. Today, you can run it from your terminal and ask it to look things up in your local files. It posts the answer when it’s ready, along with the paths it actually read.

```text
$ cd ~/AI && dou

You › What shortcut did I set for opening Raycast?
Dou #1 · Looking it up in the background. You can keep chatting.

You › While you look that up, tell me a sea otter joke.
Dou › Why did the otter hold on to its shells? Those were its savings.

Dou #1 · Done
Press ⌘ twice. Source: Guides/Keyboard Shortcuts.md
Files read: AGENTS.md → INDEX.md → Guides/INDEX.md → Guides/Keyboard Shortcuts.md
```

<sub>Illustrative session. Terminal labels are translated for this example.</sub>

## Quick start

Dou runs directly on **Node.js 22.18+ (22 LTS) or 24+**. There’s no dependency install or build step.

From the repository checkout, set `DOU_API_KEY` in your environment for DeepSeek Flash, then run:

```sh
./bin/dou --workspace ~/AI
```

The workspace needs an `AGENTS.md` and an `INDEX.md` at its root. Dou reads those first, follows the relevant directory index, and links back to the source note.

<details>
<summary>Install the shorter <code>dou</code> command</summary>

From the repository checkout:

```sh
mkdir -p ~/.local/lib/dou-agent ~/.local/bin
cp -R package.json bin src ~/.local/lib/dou-agent/
ln -sf ~/.local/lib/dou-agent/bin/dou ~/.local/bin/dou
```

With `~/.local/bin` on your `PATH`, open any workspace and run `dou`. Rerun the copy command to update an installed copy.

</details>

## In the terminal

| Command | What it does |
| --- | --- |
| `/tasks` | Show recent lookups and their status. |
| `/stop 1` | Cancel lookup #1. |
| `/new` | Start a fresh conversation while existing lookups continue. |
| `/quit` | Cancel outstanding lookups and exit. |

## How it works

```mermaid
flowchart LR
    Terminal["Terminal · dou"] --> Router["Router · chat"]
    Router -->|Stream replies| Terminal
    Router -->|Delegate a lookup| Tasks["Task manager"]
    Tasks --> Worker["Worker · independent context"]
    Worker <-->|Look up notes| Workspace["Local files"]
    Worker -->|Answer and source paths| Tasks
    Tasks -->|Post result| Terminal
```

The **router** keeps recent dialogue and decides whether to reply or delegate. Each **worker** gets its own brief and a separate conversation with the model. Dou can run two lookups at once and use recent results to answer follow-ups. The lookup tool reads Markdown and text files inside the workspace without modifying them.

Chat and task state live in the running process. Always-on execution, restart recovery, and Feishu are outside the current version. The router/worker split is inspired by the [DeepSeek Super-agent prototype](https://github.com/deepseek-ai/dsh-superagent-prototype).

## Model configuration

| Variable | Purpose |
| --- | --- |
| `DOU_API_KEY` | API key for your provider. Optional for localhost. |
| `DOU_BASE_URL` | Chat Completions API base URL, including `/v1` if required. Defaults to `https://api.deepseek.com`. |
| `DOU_MODEL` | Model ID. Defaults to `deepseek-flash` on the official DeepSeek endpoint. |

The configured provider receives recent dialogue for chat. For a lookup, it receives the task brief, the workspace rules and index, and the excerpts the worker reads.
