<h1 align="center">Dou</h1>

<p align="center"><strong>Your own personal AI agent.</strong><br>
Keep chatting while Dou works in the background.</p>

<p align="center">
  <code>TypeScript</code> · <code>Node.js</code> · <code>Runs locally</code>
</p>

---

Dou keeps the conversation moving while it works on separate tasks. Today, you can run it from your terminal and ask it to look things up in your local files. It posts the answer when it’s ready, along with the paths it actually read.

```text
$ cd ~/AI && dou

你 › 我把唤起 Raycast 的快捷键设成了什么？
Dou #1 · 正在后台查阅，可以继续聊。

你 › 等它查的时候，给我讲一句海獭冷笑话。
Dou › 海獭把贝壳抱得很紧，因为那是它的存款。

Dou #1 · 已完成
连按两下 ⌘。来源：Guides/Mac快捷键.md
实际读取：AGENTS.md → INDEX.md → Guides/INDEX.md → Guides/Mac快捷键.md
```

<sub>Illustrative session. The lookup runs while the conversation continues.</sub>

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
    Worker <-->|Read notes| Workspace["Markdown workspace"]
    Worker -->|Answer and source paths| Tasks
    Tasks -->|Post result| Terminal
```

The **router** keeps recent dialogue and decides whether to reply or delegate. It has no file tools. Each **worker** gets its own brief and can only read Markdown and text inside the workspace. Dou can run two lookups at once and use recent results to answer follow-ups.

Chat and task state live in the running process. Always-on execution, restart recovery, and Feishu are outside the current version. The router/worker split is inspired by the [DeepSeek Super-agent prototype](https://github.com/deepseek-ai/dsh-superagent-prototype).

## Model configuration

| Variable | Purpose |
| --- | --- |
| `DOU_API_KEY` | API key for your provider. Optional for localhost. |
| `DOU_BASE_URL` | Chat Completions API base URL, including `/v1` if required. Defaults to `https://api.deepseek.com`. |
| `DOU_MODEL` | Model ID. Defaults to `deepseek-flash` on the official DeepSeek endpoint. |

The configured provider receives recent dialogue for chat. For a lookup, it receives the task brief, the workspace rules and index, and the excerpts the worker reads.
