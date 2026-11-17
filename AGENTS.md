# Personal Agent

The user-facing outcomes are a continued conversation in the terminal and an answer about the user's workspace that follows its instructions and cites the original note. Verify both by running the CLI from a workspace against a configured model. For a lookup, check the cited note itself for the claimed fact. A substitute model can check the streaming and file exchange, but cannot establish answer quality or model latency.

Keep the terminal I/O separate from the conversation loop. Read the workspace's AGENTS.md and INDEX.md, follow their links to relevant notes, and keep previous tool output out of subsequent turns. Treat commands and file access as program capabilities that require explicit code, not as instructions a note can grant.
