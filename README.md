# Personal Agent

A small terminal agent with its own streaming conversation loop and a read tool for your Markdown workspace.

Use Go 1.25 or newer to build it, then start it from the directory with your `AGENTS.md` and `INDEX.md`.

```sh
cd ~/Projects/Repo/personal-agent
go build -o ~/.local/bin/personal-agent .
cd ~/AI
personal-agent
```

Set `PERSONAL_AGENT_API_KEY` in the program's environment for the default DeepSeek Flash endpoint. To use another Chat Completions compatible endpoint, set `PERSONAL_AGENT_BASE_URL` (including any `/v1` prefix) and `PERSONAL_AGENT_MODEL`. A localhost endpoint can omit the key. The configured model receives your messages, the two root files, and any note excerpts the agent reads for that turn.

The terminal keeps a short conversation in memory. Type `/new` for a fresh chat or `/quit` to exit. When you ask about your own material, the agent follows the index to the source and cites the notes it used. Long notes are read in pages, and long indexes can be searched one at a time.

The conversation loop and workspace reader live in `internal/agent`. The terminal passes in the user's text and displays the streamed answer. The [Super-agent design article and prototype](https://github.com/deepseek-ai/dsh-superagent-prototype) informed the decision to keep references in context and retrieve full material only when needed.
