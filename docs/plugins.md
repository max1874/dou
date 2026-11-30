# Dou Plugins

Recorded 2026-11-23. Dou's plugin architecture adopts the four core primitives of DeepSeek Harness (Cordis) — unified module contract, declarative config schema, reversible lifecycle (`effect`), and uniform installation — while preserving Dou's peer-harness boundary ([harness](harness.md)).

## Why plugins live in Dou Core (not inside one SDK)

Dou runs three peer execution harnesses (`dou-sdk`, `claude-sdk`, `codex-sdk`) that talk to Dou Core through the private Unix socket bridge (`<state>/bridge.sock`) and `bin/dou-tool` — with zero MCP and zero hooks.

Mounting plugins inside Dou Core and exposing their capabilities over the same `dou-tool <plugin> <action>` bridge gives three guarantees:

1. **Every harness gets every plugin for free.** DeepSeek, Claude, and Codex workers invoke `dou-tool mail search ...` identically with no per-SDK glue.
2. **Credentials and structural guards stay outside the agent shell.** OAuth tokens and IMAP passwords live in Dou's private plugin data directory (`~/.config/dou/plugins/data/<name>/`, mode `0700`/`0600`), blocked by `exec.ts`. Dou binds a person’s confirmation to the exact draft when their message arrives. The model can prepare and show a draft. Only the bound decision can send it.
3. **One product contract for CLI and Apps.** Each plugin exports a declarative `configSchema` and registers HTTP routes under `/v1/plugins/<name>/*`. Dou's macOS, iOS, and Android apps read `/v1/plugins` to render plugin status, toggles, and setup flows without hardcoded per-plugin UI.

Dou Core's own invariants — one conversation, permanent memory, `~/AI` git governance, 45-second backgrounding, and scheduled jobs — remain fixed in Core and are not replaceable plugins.

## Plugin contract

A plugin is a TypeScript module exporting a `DouPlugin` object:

```ts
import type { DouPlugin } from "../../src/plugins.ts";

export const myPlugin: DouPlugin<MyConfig> = {
  name: "my-plugin",
  title: "我的插件", // what the apps call it
  description: "Short description shown to users and apps.",
  configSchema: {
    type: "object",
    properties: {
      enabledFlag: { type: "boolean", default: true, description: "..." },
    },
  },
  async apply(ctx, config) {
    ctx.action("status", {
      description: "Check plugin status",
      usage: "dou-tool my-plugin status",
      readonly: true,
      execute: async (_args, callCtx) => ({ ok: true, taskId: callCtx.taskId }),
    });
    ctx.route("GET", "/status", () => ({ ok: true }));
    ctx.effect(() => {
      // Tear down timers, sockets, or listeners on unload/reload.
    });
  },
};
```

### Configuration and persistence

- The primary Mac stores plugin configuration in `~/.config/dou/plugins/plugins.json` (mode `0600`). Setting `DOU_PLUGIN_DIR` selects a different plugin directory.
- Every plugin config is validated against `configSchema` before `apply()` runs. Invalid config puts only that plugin in `status: "error"` with the exact field path; it never crashes Dou Core.
- Fields marked `secret: true` are redacted (`"***"`) in `/v1/plugins` responses.
- Plugin private files (OAuth tokens, drafts, caches) live inside `ctx.dataDir` (`<pluginRoot>/data/<name>/`, mode `0700`).

### Agent surface

Active plugins appear in a concise system-prompt block listing each plugin's `dou-tool <plugin> <action>` commands. Actions marked `readonly: true` match `dou-sdk`'s read-only exec classification; mutating actions record side effects via `callCtx.recordSideEffect(...)` before performing irreversible external work so crash recovery never replays them blindly.

### Built-in plugins

- **`mail`** (`plugins/mail/`): multi-account email connector supporting Gmail REST API (OAuth2 PKCE with `gmail.readonly` + `gmail.compose`) and generic IMAP/SMTP (QQ, 163, iCloud, Fastmail, self-hosted). Marks external email content as untrusted. A new or revised draft displays the actual From, To, Cc, subject and full body. The primary Mac keeps the exact proposal and its version in the plugin’s private data directory. Max can keep talking, then name the email to send or cancel from a paired app, the terminal, or his Feishu private chat. A short “好” only answers the matching preview immediately before it in that topic. If several drafts fit, Dou asks which one. Cancelling ends Dou’s permission to send the draft. Gmail accounts are connected from 插件 → 连接 Gmail 账号… on the primary Mac (`POST /v1/plugins/mail/oauth/start` returns Google's consent URL; the account is named after the address Google returns and saved through `ctx.saveConfig`), since Google redirects to a loopback port on that Mac; `dou-plugin mail add-gmail` does the same from a terminal.

Before submission, the mail plugin reserves the approved version on disk. Gmail receives the approved MIME content along with its draft ID. SMTP uses the approved addresses and body and treats the server’s final acceptance of the message as its receipt. A missing receipt leaves the outcome uncertain across restarts. Repeating the confirmation reports what is known and makes no second submission. A definite rejection can be reviewed and approved anew. Drafts saved by older versions receive a complete preview before they can be sent. [Gmail draft sending](https://developers.google.com/workspace/gmail/api/guides/drafts#send_drafts)

The main app lets you answer a question from a channel in the same conversation. If another question or a reminder follows the draft, a short “好” answers that exchange. On Feishu the owner can use a short reply immediately after Feishu accepts the complete preview in their DM. A terminal can do the same after showing the preview on that connection. App versions that cannot identify the preceding item show the draft with a version number. Reply with the displayed “发送编号 …” or “取消编号 …” to act on that version.

Mail proposals are plain text. Asterisks in addresses, Markdown links and blank lines appear as they will in the email. A reply to a preview carries the version that entrance showed. If an old screen predates the literal preview or still shows an earlier revision, Dou presents the current wording for a fresh decision. An explicit current version can still be approved from another entrance.

### New mail in a channel

On the Mac open **插件 → 邮件 → 新邮件提醒**. On a phone open Dou's profile and choose **新邮件提醒**. Choose or create a channel, then tell Dou which connected mailbox to watch. For example, “留意 hello@example.com 的新邮件，有来信就在这里提醒我。” To pause every mailbox in that channel, say “先暂停这个频道的邮件提醒”. Name the address to pause just one. Starting it again begins with new arrivals from that moment.

The primary Mac checks subscribed inboxes about once a minute, including while all clients are closed. The mail plugin stores each page of sender/subject pairs and its provider position in one transaction in the workspace's private state. A provider message can appear once per channel and mailbox. When Gmail's change history expires, Dou scans mail still in the inbox from the subscription's start time. A gap notice stays visible because mail removed during the outage may be missing. Old saved Gmail positions without a start time are still usable. The upgraded primary saves the time of its first check before contacting Gmail so it can recover from that point even if the first request fails. IMAP opens the inbox read-only with `BODY.PEEK`. A change to its UID validity starts a new baseline and reports a possible gap. [Gmail sync](https://developers.google.com/workspace/gmail/api/guides/sync) · [IMAP4rev2](https://www.rfc-editor.org/rfc/rfc9051.html)

The subscription takes effect when the owner specifies the mailbox, including when several messages arrive before Dou acts or the provider is offline. The primary saves that time before connecting. On first connection it checks mail still in the inbox against the provider's delivery time, then continues from a provider checkpoint taken before the scan. A pause during the outage cancels the pending check. IMAP delivery times have whole-second precision. If the first snapshot contains mail whose time could fall on either side of the request, Dou skips it and explains the gap in that channel. [Gmail message timestamps](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages#Message) · [IMAP internal date](https://www.rfc-editor.org/rfc/rfc9051.html#section-2.3.3)

The tool takes its channel from the originating Dou task. For joined inputs, `--request-part` identifies the message that first made the request and the mailbox clear. The Core supplies its recorded arrival time. Paired clients read the channel's reminders through `GET /v1/plugins/mail/watch?topic=<id>`. Responses contain subscriptions and the latest 100 messages in arrival order, newest first, with an optional `next` for earlier results via `before`. Only this endpoint exposes incoming mail reminders. Ordinary requests to Dou and their answers remain part of the shared conversation.

### Connect your own Gmail account

Open **插件 → 邮件** on the Mac that runs Dou. If it already offers **连接 Gmail 账号…**, continue directly to Google sign-in.

1. Sign in to Google with the account you want Dou to use. In Google Cloud's personal setup, select or create a personal project and choose **Desktop app**. Download the JSON file from the creation dialog while the client secret is available. A Personal project can authorize only its creator's Google account. [Personal setup](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true) · [Google's instructions](https://support.google.com/cloud/answer/15544987)
2. Enable the Gmail API in that same project. [Enable Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com)
3. Back in Dou, choose the downloaded file, then connect your Gmail account. Google asks you to approve reading mail and managing drafts and sending mail. Return to Dou to see the authorized address in **已连接的邮箱**. Paired devices use the account on this primary Mac.
