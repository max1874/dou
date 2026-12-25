# Dou Plugins

Recorded 2026-11-23. Dou's plugin architecture adopts the four core primitives of DeepSeek Harness (Cordis) — unified module contract, declarative config schema, reversible lifecycle (`effect`), and uniform installation — while preserving Dou's peer-harness boundary ([harness](harness.md)).

## Why plugins live in Dou Core (not inside one SDK)

Dou runs three peer execution harnesses (`dou-sdk`, `claude-sdk`, `codex-sdk`) that talk to Dou Core through the private Unix socket bridge (`<state>/bridge.sock`) and `bin/dou-tool` — with zero MCP and zero hooks.

Mounting plugins inside Dou Core and exposing their capabilities over the same `dou-tool <plugin> <action>` bridge gives three guarantees:

1. **Every harness gets every plugin for free.** DeepSeek, Claude, and Codex workers invoke `dou-tool mail search ...` identically with no per-SDK glue.
2. **Credentials and structural guards stay outside the agent shell.** OAuth tokens live in Dou's private plugin data directory (`~/.config/dou/plugins/data/<name>/`, mode `0700`/`0600`), blocked by `exec.ts`. Dou binds a person's confirmation to the exact draft when their message arrives. The model can prepare and show a draft; only the bound decision can send it.
3. **One product contract for CLI and Apps.** Each plugin exports a declarative `configSchema` and registers HTTP routes under `/v1/plugins/<name>/*`. Dou's macOS, iOS, and Android apps read `/v1/plugins` to render plugin status, toggles, and setup flows without hardcoded per-plugin UI.

Dou Core's own invariants — one conversation, permanent memory, `~/AI` git governance, moving a task to the background when a new message arrives, and scheduled jobs — remain fixed in Core and are not replaceable plugins.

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

- The primary Mac stores plugin configuration in `~/.config/dou/plugins/plugins.json` (mode `0600`). Setting `DOU_PLUGIN_DIR` selects a different plugin directory. A Dou under `DOU_STATE_DIR` keeps them in its own state folder; run `dou-plugin` in its notes folder with the same `DOU_STATE_DIR`.
- Every plugin config is validated against `configSchema` before `apply()` runs. Invalid config puts only that plugin in `status: "error"` with the exact field path; it never crashes Dou Core.
- Fields marked `secret: true` are redacted (`"***"`) in `/v1/plugins` responses.
- Plugin private files (OAuth tokens, drafts, caches) live inside `ctx.dataDir` (`<pluginRoot>/data/<name>/`, mode `0700`).

### Agent surface

Active plugins appear in a concise system-prompt block listing each plugin's `dou-tool <plugin> <action>` commands. Actions marked `readonly: true` match `dou-sdk`'s read-only exec classification; mutating actions record side effects via `callCtx.recordSideEffect(...)` before performing irreversible external work, so a crashed task is never replayed blindly.

## Mail

The `mail` plugin (`plugins/mail/`) connects several accounts: Gmail through its REST API (OAuth2 PKCE with `gmail.modify`, which reads, drafts, sends and marks mail read but cannot delete it permanently; an account connected before 2026-12-02 holds the earlier read-only grant until it is connected again). IMAP/SMTP (QQ and other providers) was removed on 2026-12-08: no account had used it, and Max had put QQ Mail off. External mail content is marked untrusted. A mail's HTML is read as it would look: links keep their address, text styled to be invisible is left out, and `missing` in the result says what the text lacks (a body Gmail only gave a snippet of, a part too large, hidden words). Hiding is read from a tag's own attributes and inline style, not from a `<style>` sheet, so the text stays wrapped as untrusted either way.

### Sending a draft

A new or revised draft shows the actual From, To, Cc, subject and full body as plain text: asterisks in addresses, Markdown links and blank lines appear as they will in the email. The primary Mac keeps the exact proposal and its version in the plugin's private data directory, and that record, not the provider's draft, is what gets sent. A short "好" or "取消" from Max decides the draft only when its preview is the last thing said where he answers: in a channel, or in the main conversation, which also shows every channel; on Feishu, only a preview Feishu asked for and has received. A later reply, another task or a reminder in between means Dou shows the draft again for a fresh answer. On Feishu a long preview arrives whole, in several messages.

Before submission the plugin marks the draft as sending on disk. Gmail receives the approved MIME content along with its draft ID. A failure before anything reached the provider (the sender no longer matches the account, a Gmail sign-in that cannot be renewed) leaves the draft ready to approve again. Once the message may have reached the provider, a failure leaves the outcome unknown: Dou says so, asks Max to look in his Sent folder, and never submits that draft again. [Gmail draft sending](https://developers.google.com/workspace/gmail/api/guides/drafts#send_drafts)

### New mail

Tell Dou which connected mailbox to watch, from any entrance, for example “hello@example.com 有新邮件提醒我。” Each new message then appears in Max's conversation in the apps, with a push to the iPhone, as a notice with its sender and subject, with no model call. There is no separate mail-watch screen. To pause every watched mailbox say “先暂停邮件提醒”, or name one address; resuming starts with new arrivals from that moment. Until 2026-12-15 a watch belonged to a channel, which none of the entrances in use could name, so each of Max's three requests to watch mail was refused or never made; the watch is now Dou's (Max, 2026-12-15, choosing this from the initiative conjecture).

Dou checks subscribed inboxes about once a minute, also while every client is closed, and keeps one position per mailbox in the workspace's private state: Gmail's history ID. The position is taken when Max asks; if the mailbox cannot be reached then, Dou says so and starts from the first check that reaches it. When the provider can no longer list changes since that position (an expired Gmail history ID), Dou takes a new position and says once that mail may have been missed. Pointing an alias at another mailbox pauses its watch with a notice. [Gmail sync](https://developers.google.com/workspace/gmail/api/guides/sync)

### Connect your own Gmail account

Open **插件 → 邮件** on the Mac that runs Dou. If it already offers **连接 Gmail 账号…**, continue directly to Google sign-in. Google returns to a listener on that Mac, which is why the connection starts there (`POST /v1/plugins/mail/oauth/start`; `dou-plugin mail add-gmail` does the same from a terminal). The account is named after the address Google returns.

1. Sign in to Google with the account you want Dou to use. In Google Cloud's personal setup, select or create a personal project and choose **Desktop app**. Download the JSON file from the creation dialog while the client secret is available. A Personal project can authorize only its creator's Google account. [Personal setup](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true) · [Google's instructions](https://support.google.com/cloud/answer/15544987)
2. Enable the Gmail API in that same project. [Enable Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com)
3. Back in Dou, choose the downloaded file, then connect your Gmail account. Google asks you to approve reading mail and managing drafts and sending mail. Return to Dou to see the authorized address in **已连接的邮箱**. Paired devices use the account on this primary Mac.
