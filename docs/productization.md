# Productization (proposal, not decided)

On 2026-11-20, after comparing Dou with Linger ([competitors](competitors.md)), Max asked how Dou could become a product. This page records the proposal from that discussion. Nothing in it is decided and nothing is built. Turning Dou from Max's own agent into a product changes the premise in `AGENTS.md` ("Why Dou exists"), so that file changes first, once Max decides.

## Proposed shape

**Open source and self-hosted first; charge later for reaching your own Dou from the phone.**

- **Each user runs their own Dou on an always-on computer of their own.** "One person, one Dou" carries over unchanged: one Dou for each person.
- **What sets it apart is that your notes are the memory.** That memory is a plain Markdown folder the user can read and edit. Every change is a git commit they can undo, and answers quote the source line. Linger extracts a wiki for you, and Cindy syncs memory through its own service. The people Dou is for are those who already keep Markdown notes (Obsidian, or `AGENTS.md` files for Claude Code and Codex) and do not want them hosted by someone else.
- **Later revenue: the relay.** The hard part of self-hosting is reaching the agent from the phone away from home, and Dou's relay ([relay](relay.md)) already does this. The relay is end-to-end encrypted, so whoever runs it cannot read the notes. Obsidian works the same way: the app is free and Sync is paid.
- **Not a hosted service.** A hosted Dou needs accounts, keeps other people's notes on Max's servers and pays for their model calls. It would also compete head-on with Linger, Doubao and the like.

This follows the path of Max's public skills and the `open-` tools.

## Main risk: day one

Dou is useful to Max because `~/AI` has a routing table (`AGENTS.md`) and an `INDEX.md`, built with agents over months. With an empty folder or an untidy Obsidian vault, Dou is a chatbot that searches files. So the product has to be useful on day one:

1. **Import.** Dou reads the user's notes folder once and drafts `INDEX.md` and a routing table for the user to confirm.
2. **Growth.** "Write this down" keeps adding to the notes. This is already the second outcome Dou must deliver.

## Gaps before someone else can install it

In order of how much they block:

1. **Workspace setup.** The program assumes the workspace's `AGENTS.md` and `INDEX.md` already exist.
2. **Installation.** Today it means a Swift host, a Node service and a machine-local launcher that holds the credentials. A product needs one Mac app with a setup step: pick the notes folder, paste a DeepSeek key, and optionally give a git remote.
3. **Entrances.** Feishu makes each user create their own bot app, which is too much to ask. The phone apps over the relay become the main entrance, and Feishu stays an option.
4. **Max-specific settings.** Beijing time, lunar dates and Chinese prompts.
5. **iPhone distribution.** This is already blocked on Max accepting the Paid Applications agreement in App Store Connect.

## First step: a second user

Install Dou on a friend's Mac, with their own Obsidian vault, and write down every point where they get stuck.

Acceptance: without Max's help, they install it, ask a question about their own notes and get an answer with its source line. They then say "write this down" and see the note change.

## Decisions waiting on Max

Each comes with a recommendation.

1. **Purpose.** Reputation and open-source standing first, not revenue. Charge for the relay once it and the phone apps are steady.
2. **First users.** Chinese-speaking developers and knowledge workers who keep Markdown notes and use Claude Code or Codex, the people most like Max.
3. **Order.** Finish Max's own Dou first (iPhone TestFlight, Android acceptance, deploying the v2 apps), then the second-user step.
