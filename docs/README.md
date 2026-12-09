# Dou's documents

Which document owns what. A fact lives in one place; the others link to it. Why Dou exists and the rules Max set for working on it are in [`AGENTS.md`](../AGENTS.md).

| Document | Owns |
| --- | --- |
| [Architecture](architecture.md) | The module map, what each boundary owns, and how a task runs: the conversation, background tasks, memory, recovery, notes and git, Feishu, images, the trace. Where new work goes. |
| [Harness](harness.md) | The `Harness` contract between the Core and the loops that run a turn (`dou-sdk`, `claude-sdk`, `codex-sdk`), the `dou-tool` bridge, and what `dou-sdk` contains. |
| [Super-agent](super-agent.md) | What Dou took from DeepSeek's Super-agent article and prototype, what it left out, and why. |
| [Apps](apps.md) | The Mac, iPhone and Android apps, the HTTP interface they use, building, deploying and releasing. |
| [Relay](relay.md) | Pairing, the relay server and its end-to-end encryption. |
| [Plugins](plugins.md) | The plugin contract and the mail plugin: drafts, sending, new-mail notices, connecting Gmail. |
| [Schedule](schedule.md) | Scheduled jobs: the note's format, firing, catch-up after downtime. |
| [Verification](verification.md) | Acceptance scenarios (V1…), the benchmark, and the record of failures and the guards they left. |
| [Productization](productization.md) | How Dou could become a product: what Max settled, what is open, what blocks a second user. |
| [Competitors](competitors.md) | Products close to Dou, compared request by request. |
| [Proposals](proposals/) | Dated proposals written for a decision; each says what became of it. |
| [DESIGN.md](../DESIGN.md) | How the apps look and every verdict Max gave on it. |
