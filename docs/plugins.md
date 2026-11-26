# Dou Plugins

Recorded 2026-11-23. Dou's plugin architecture adopts the four core primitives of DeepSeek Harness (Cordis) — unified module contract, declarative config schema, reversible lifecycle (`effect`), and uniform installation — while preserving Dou's peer-harness boundary ([harness](harness.md)).

## Why plugins live in Dou Core (not inside one SDK)

Dou runs three peer execution harnesses (`dou-sdk`, `claude-sdk`, `codex-sdk`) that talk to Dou Core through the private Unix socket bridge (`<state>/bridge.sock`) and `bin/dou-tool` — with zero MCP and zero hooks.

Mounting plugins inside Dou Core and exposing their capabilities over the same `dou-tool <plugin> <action>` bridge gives three guarantees:

1. **Every harness gets every plugin for free.** DeepSeek, Claude, and Codex workers invoke `dou-tool mail search ...` identically with no per-SDK glue.
2. **Credentials and structural guards stay outside the agent shell.** OAuth tokens and IMAP passwords live in Dou's private plugin data directory (`~/.config/dou/plugins/data/<name>/`, mode `0700`/`0600`), blocked by `exec.ts`. Guards like "cannot send an email in the same task that read external email" are enforced in Dou Core regardless of which model or SDK is running.
3. **One product contract for CLI and Apps.** Each plugin exports a declarative `configSchema` and registers HTTP routes under `/v1/plugins/<name>/*`. Dou's macOS, iOS, and Android apps read `/v1/plugins` to render plugin status, toggles, and setup flows without hardcoded per-plugin UI.

Dou Core's own invariants — one conversation, permanent memory, `~/AI` git governance, 30–45s backgrounding, and scheduled jobs — remain fixed in Core and are not replaceable plugins.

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

- Config file: `~/.config/dou/plugins.json` (mode `0600`), or `$DOU_PLUGIN_DIR/plugins.json` when overridden (isolated test runs default under `DOU_STATE_DIR/plugins/`).
- Every plugin config is validated against `configSchema` before `apply()` runs. Invalid config puts only that plugin in `status: "error"` with the exact field path; it never crashes Dou Core.
- Fields marked `secret: true` are redacted (`"***"`) in `/v1/plugins` responses.
- Plugin private files (OAuth tokens, drafts, caches) live inside `ctx.dataDir` (`<pluginRoot>/data/<name>/`, mode `0700`).

### Agent surface

Active plugins appear in a concise system-prompt block listing each plugin's `dou-tool <plugin> <action>` commands. Actions marked `readonly: true` match `dou-sdk`'s read-only exec classification; mutating actions record side effects via `callCtx.recordSideEffect(...)` before performing irreversible external work so crash recovery never replays them blindly.

### Built-in plugins

- **`mail`** (`plugins/mail/`): multi-account email connector supporting Gmail REST API (OAuth2 PKCE with `gmail.readonly` + `gmail.compose`) and generic IMAP/SMTP (QQ, 163, iCloud, Fastmail, self-hosted). Enforces deterministic prompt-injection sanitization (`<untrusted_email>`) and a cross-turn send guard (cannot `send-draft` in any task that called `read` or created/updated that draft). Drafts Dou saves stay listed in `<dataDir>/pending-drafts.json` until sent, and `dou-tool mail drafts` returns them, so the confirming message finds its draft without reading mail. Gmail accounts are connected from 插件 → 连接 Gmail 账号… on the primary Mac (`POST /v1/plugins/mail/oauth/start` returns Google's consent URL; the account is named after the address Google returns and saved through `ctx.saveConfig`), since Google redirects to a loopback port on that Mac; `dou-plugin mail add-gmail` does the same from a terminal.
