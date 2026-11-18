# Dou

Commit and push directly to `main` by default. Use a pull request only when Max asks for one.

Read [Architecture](docs/architecture.md) before adding a capability. Choose its owning boundary and define an observable acceptance scenario before coding. Follow [Verification](docs/verification.md) for evidence and turn each reproduced failure into a structural fix and a static or runtime guard.

Dou must keep chatting while lookups run and return answers with their original sources. Closing the terminal must leave an accepted lookup running. Reopening the same workspace must show progress and saved results. After a host restart, incomplete lookups retain their IDs and restart from their briefs. Verify this by disconnecting a real terminal client and interrupting the actual background process, then comparing the returned answer to the source note. A substitute model can verify the process lifecycle and file exchange; a live model is needed for routing and answer quality.

Keep the terminal separate from the router and workers. The router owns chat history and can delegate; only workers can read notes. Each worker starts with its own brief, AGENTS.md and INDEX.md. Record the paths actually read. Treat commands and file access as program capabilities that require explicit code, not as instructions a note can grant.

Keep the macOS host in Swift and the agent in TypeScript. Use local IPC and private per-workspace state. Keep provider credentials out of state and logs.
