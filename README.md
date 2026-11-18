# Dou

A personal agent for your Markdown workspace. Dou can keep chatting while separate workers look up your notes.

Use Go 1.25 or newer to build it, then start it from the directory with your `AGENTS.md` and `INDEX.md`.

```sh
cd ~/Projects/Repo/dou-agent
go build -o ~/.local/bin/dou .
cd ~/AI
dou
```

Set `DOU_API_KEY` in the program's environment for the default DeepSeek Flash endpoint. To use another Chat Completions compatible endpoint, set `DOU_BASE_URL` (including any `/v1` prefix) and `DOU_MODEL`. A localhost endpoint can omit the key. The model sees recent dialogue for chat and, for each lookup, the task brief, workspace rules, indexes, and retrieved note excerpts.

Ask a normal question to chat, or ask about your own notes to start a numbered lookup. You can keep chatting while a lookup runs. Dou posts each result with the paths it actually read, and can discuss the two latest completed lookups from the current conversation. Use `/tasks` to see recent tasks and `/stop 1` to cancel task 1. `/new` clears the chat context without stopping existing tasks; `/quit` cancels outstanding lookups and exits. Chat and task state are in memory.

The router owns conversation history and can submit, but cannot run, a lookup. Each worker gets a standalone brief and follows AGENTS.md and INDEX.md to the source in its own model conversation. Workers can only read Markdown and text within the workspace. Dou runs up to two lookups at once and delivers the results as completion events. The [Super-agent design and prototype](https://github.com/deepseek-ai/dsh-superagent-prototype) informed that separation.
