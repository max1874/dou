import { join } from "node:path";
import { PluginSetupError, type DouPlugin, type PluginActionContext } from "../../src/plugins.ts";
import { GmailDriver, startGmailLoopbackAuth } from "./gmail.ts";
import type { GmailAccountConfig, GmailOAuthClient, MailDraftResult, MailSummary } from "./gmail.ts";
import { ImapDriver } from "./imap.ts";
import type { ImapAccountConfig } from "./imap.ts";
import { Drafts, decisionStatus, preview, type SavedDraft } from "./drafts.ts";
import { normalizeDraft, NotSent } from "./sanitize.ts";
import { mountMailWatch } from "./watch.ts";

export type MailAccountEntry = GmailAccountConfig | ImapAccountConfig;

export type MailPluginConfig = {
  gmailClientId: string;
  gmailClientSecret: string;
  accounts: MailAccountEntry[];
};

type AnyDriver = GmailDriver | ImapDriver;

function str(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

function num(value: unknown, fallback: number): number {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : fallback;
}

function bool(value: unknown): boolean {
  return value === true || value === "true" || value === "1";
}

export const mailPlugin: DouPlugin<MailPluginConfig> = {
  name: "mail",
  title: "邮件",
  description: "读、搜、总结你的邮件，起草回复；发出去之前一定先问你",
  defaultEnabled: true,
  localConfigOnly: true,
  configSchema: {
    type: "object",
    properties: {
      gmailClientId: { type: "string", default: "", description: "Google OAuth Desktop Client ID (shared across Gmail accounts)" },
      gmailClientSecret: { type: "string", default: "", secret: true, description: "Google OAuth Desktop Client Secret" },
      accounts: {
        type: "array",
        default: [],
        description: "Configured email accounts (Gmail OAuth2 or IMAP/SMTP)",
        items: {
          type: "object",
          properties: {
            alias: { type: "string", required: true, description: "Short unique account alias (e.g. gmail, qq)" },
            email: { type: "string", required: true, description: "Email address" },
            provider: { type: "string", required: true, description: "gmail or imap" },
            host: { type: "string", description: "IMAP host (imap provider only, e.g. imap.qq.com)" },
            port: { type: "number", description: "IMAP port (default 993)" },
            smtpHost: { type: "string", description: "SMTP host (imap provider only, e.g. smtp.qq.com)" },
            smtpPort: { type: "number", description: "SMTP port (default 465)" },
            username: { type: "string", description: "IMAP/SMTP username if different from email" },
            tls: { type: "boolean", description: "Use TLS (default true; false allowed on localhost only)" },
            apiBase: { type: "string", description: "Optional Gmail API base URL override" },
            tokenUrl: { type: "string", description: "Optional OAuth token URL override" },
          },
        },
      },
    },
  },

  apply(ctx, config) {
    const client: GmailOAuthClient = {
      clientId: str(config.gmailClientId),
      clientSecret: str(config.gmailClientSecret),
    };
    const drivers = new Map<string, AnyDriver>();
    for (const acc of config.accounts ?? []) {
      const alias = acc.alias.trim().toLowerCase();
      if (!/^[a-z0-9][a-z0-9._-]{0,31}$/u.test(alias)) {
        throw new PluginSetupError(`邮件插件的设置不对：账号简称「${acc.alias}」只能用字母、数字和 . _ -`);
      }
      if (drivers.has(alias)) throw new PluginSetupError(`邮件插件的设置不对：有两个账号都叫「${alias}」`);
      if (acc.provider === "gmail") {
        drivers.set(alias, new GmailDriver({ ...acc, alias }, client, ctx.dataDir));
      } else if (acc.provider === "imap") {
        if (!acc.host || !acc.smtpHost) {
          const lacking = [!acc.host && "IMAP", !acc.smtpHost && "SMTP"].filter(Boolean).join(" 和 ");
          throw new PluginSetupError(`邮件插件的设置不完整：${acc.email} 缺少 ${lacking} 地址`);
        }
        drivers.set(alias, new ImapDriver({ ...acc, alias }, ctx.dataDir));
      } else {
        throw new PluginSetupError(`邮件插件的设置不对：${acc.email} 的类型只能是 gmail 或 imap`);
      }
    }

    const drafts = new Drafts(join(ctx.dataDir, "pending-drafts.json"));
    const activeAuthSessions = new Set<() => void>();
    ctx.matchReply(drafts.match.bind(drafts));
    ctx.effect(() => {
      for (const close of activeAuthSessions) close();
      activeAuthSessions.clear();
    });

    function show(draft: MailDraftResult, call: PluginActionContext) {
      call.present(preview(draft), drafts.propose(draft));
      return draft;
    }

    function resolveAccount(raw: unknown): AnyDriver {
      const name = str(raw).toLowerCase();
      if (!name) {
        if (drivers.size === 1) return drivers.values().next().value!;
        throw new Error(`--account is required (configured: ${[...drivers.keys()].join(", ") || "none"})`);
      }
      const exact = drivers.get(name);
      if (exact) return exact;
      // Also allow matching by full email address.
      for (const d of drivers.values()) {
        if (d.account.email.toLowerCase() === name) return d;
      }
      throw new Error(`unknown mail account "${name}" (configured: ${[...drivers.keys()].join(", ") || "none"})`);
    }

    function selectTargets(rawAccount: unknown): AnyDriver[] {
      if (str(rawAccount)) return [resolveAccount(rawAccount)];
      if (!drivers.size) throw new Error("no mail accounts configured yet");
      return [...drivers.values()];
    }

    mountMailWatch(ctx, drivers, resolveAccount);

    ctx.action("accounts", {
      description: "List all configured email accounts and whether each is authorized",
      usage: "dou-tool mail accounts",
      readonly: true,
      async execute() {
        const accounts = await Promise.all([...drivers.values()].map(async d => ({
          alias: d.account.alias,
          email: d.account.email,
          provider: d.account.provider,
          authorized: d instanceof GmailDriver ? await d.hasToken() : await d.hasSecret(),
        })));
        return { accounts };
      },
    });

    ctx.action("list", {
      description: "List recent emails across all accounts or one --account",
      usage: "dou-tool mail list [--account <alias>] [--limit 20] [--unread]",
      readonly: true,
      async execute(args, callCtx) {
        const targets = selectTargets(args.account);
        const limit = num(args.limit, 15);
        const unreadOnly = bool(args.unread);
        const settled = await Promise.allSettled(targets.map(d =>
          d instanceof GmailDriver ? d.list(limit, unreadOnly, callCtx.signal) : d.list(limit, unreadOnly),
        ));
        const messages: MailSummary[] = [];
        const errors: { account: string; error: string }[] = [];
        settled.forEach((res, i) => {
          const alias = targets[i]!.account.alias;
          if (res.status === "fulfilled") messages.push(...res.value);
          else errors.push({ account: alias, error: res.reason instanceof Error ? res.reason.message : String(res.reason) });
        });
        messages.sort((a, b) => b.timestamp - a.timestamp);
        return { messages: messages.slice(0, limit * Math.min(targets.length, 3)), ...(errors.length ? { errors } : {}) };
      },
    });

    ctx.action("search", {
      description: "Search emails across all accounts or one --account",
      usage: 'dou-tool mail search --query "<keywords>" [--account <alias>] [--limit 15]',
      readonly: true,
      async execute(args, callCtx) {
        const query = str(args.query) || str(args._);
        if (!query) throw new Error("search requires --query <keywords>");
        const targets = selectTargets(args.account);
        const limit = num(args.limit, 15);
        const settled = await Promise.allSettled(targets.map(d =>
          d instanceof GmailDriver ? d.search(query, limit, callCtx.signal) : d.search(query, limit),
        ));
        const messages: MailSummary[] = [];
        const errors: { account: string; error: string }[] = [];
        settled.forEach((res, i) => {
          const alias = targets[i]!.account.alias;
          if (res.status === "fulfilled") messages.push(...res.value);
          else errors.push({ account: alias, error: res.reason instanceof Error ? res.reason.message : String(res.reason) });
        });
        messages.sort((a, b) => b.timestamp - a.timestamp);
        return { query, messages: messages.slice(0, limit * Math.min(targets.length, 3)), ...(errors.length ? { errors } : {}) };
      },
    });

    ctx.action("read", {
      description: "Read one email safely (hidden HTML stripped, wrapped in <untrusted_email>)",
      usage: "dou-tool mail read --account <alias> --id <messageId> [--max-chars 12000]",
      readonly: true,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const id = str(args.id) || str(args._);
        if (!id) throw new Error("read requires --id <messageId>");
        const maxChars = num(args["max-chars"] ?? args.maxChars, 12_000);
        return driver instanceof GmailDriver
          ? await driver.read(id, maxChars, callCtx.signal)
          : await driver.read(id, maxChars);
      },
    });

    ctx.action("mark-read", {
      description: "Mark emails as read in the mailbox",
      usage: "dou-tool mail mark-read --account <alias> --id <messageId>[,<messageId>…]",
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const ids = (str(args.id) || str(args._)).split(",").map(id => id.trim()).filter(Boolean);
        if (!ids.length) throw new Error("mark-read requires --id <messageId>");
        callCtx.recordSideEffect(`把 ${driver.account.email} 的 ${ids.length} 封邮件标为已读`);
        await (driver instanceof GmailDriver ? driver.markRead(ids, callCtx.signal) : driver.markRead(ids));
        return { account: driver.account.alias, read: ids };
      },
    });

    ctx.action("draft-reply", {
      description: "Create a threaded reply draft (never sends; show the draft to the user for confirmation)",
      usage: 'dou-tool mail draft-reply --account <alias> --id <messageId> --body "<reply text>" [--cc <addr>]',
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const replyToId = str(args.id) || str(args["reply-to"]);
        const body = str(args.body);
        if (!replyToId || !body) throw new Error("draft-reply requires --id <messageId> and --body <text>");
        const draft = driver instanceof GmailDriver
          ? await driver.createDraft({ replyToId, to: str(args.to), cc: str(args.cc), subject: str(args.subject), body }, callCtx.signal)
          : await driver.createDraft({ replyToId, to: str(args.to), cc: str(args.cc), subject: str(args.subject), body });
        return show(draft, callCtx);
      },
    });

    ctx.action("draft-new", {
      description: "Create a new email draft (never sends; show the draft to the user for confirmation)",
      usage: 'dou-tool mail draft-new --account <alias> --to <addr> --subject "<subject>" --body "<body>" [--cc <addr>]',
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const to = str(args.to);
        const subject = str(args.subject);
        const body = str(args.body);
        if (!to || !subject || !body) throw new Error("draft-new requires --to, --subject, and --body");
        const draft = driver instanceof GmailDriver
          ? await driver.createDraft({ to, cc: str(args.cc), subject, body }, callCtx.signal)
          : await driver.createDraft({ to, cc: str(args.cc), subject, body });
        return show(draft, callCtx);
      },
    });

    ctx.action("update-draft", {
      description: "Update a draft awaiting the user's decision, and show the new wording",
      usage: 'dou-tool mail update-draft --account <alias> --draft-id <draftId> --body "<new body>" [--to <addr>] [--cc <addr>] [--subject "<subject>"]',
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const draftId = str(args["draft-id"] ?? args.draftId ?? args.id);
        const body = str(args.body);
        if (!draftId || !body) throw new Error("update-draft requires --draft-id and --body");
        const old = drafts.find(driver.account.alias, draftId);
        if (!old) throw new Error("找不到这封草稿，请重新起草。");
        if (old.state !== "ready") throw new Error("这封邮件已经处理过，不能再修改。");
        const draft = normalizeDraft({
          ...old, to: str(args.to) || old.to, cc: typeof args.cc === "string" ? args.cc.trim() : old.cc, subject: str(args.subject) || old.subject, body,
        });
        if (driver instanceof GmailDriver) await driver.updateDraft(draft, callCtx.signal);
        return show(draft, callCtx);
      },
    });

    ctx.action("drafts", {
      description: "List drafts awaiting the user's decision",
      usage: "dou-tool mail drafts [--account <alias>]",
      readonly: true,
      execute(args) {
        const account = str(args.account) && resolveAccount(args.account).account.alias;
        return { drafts: drafts.all().filter(d => d.state === "ready" && (!account || d.account === account)) };
      },
    });

    ctx.action("review-draft", {
      description: "Show a draft again exactly as it will be sent (sender, To, Cc, subject, full body) and wait for the user",
      usage: "dou-tool mail review-draft --account <alias> --draft-id <id>",
      readonly: true,
      execute(args, call) {
        const draft = drafts.find(resolveAccount(args.account).account.alias, str(args["draft-id"] ?? args.id));
        const status = draft && decisionStatus(draft);
        if (!draft || (!status && draft.state !== "ready")) throw new Error("找不到这封邮件，请重新起草。");
        call.present(status ?? preview(draft), status ? undefined : draft.version);
        return status ?? draft;
      },
    });

    for (const action of ["send-draft", "cancel-draft"] as const) {
      ctx.action(action, {
        description: "Only the user's own yes or no to the draft just shown sends or cancels it",
        usage: "Dou runs this itself when the user answers a draft preview",
        async execute(args, call) {
          if (!call.confirmedReply) throw new Error("需要用户亲自确认这封邮件。请用 review-draft 展示原文，等用户回答。");
          const draft = drafts.all().find(d => d.version === args.version);
          // A restarted confirmation lands here too: whatever was already recorded is the answer, never a second submission.
          const status = draft && decisionStatus(draft);
          if (draft && status) {
            if (draft.state === "sending" || draft.state === "unknown") throw new Error(status);
            call.present(status);
            return status;
          }
          if (draft?.state !== "ready") throw new Error("草稿已变更，请查看最新内容后再决定。");
          const done: SavedDraft = { ...draft, body: "", state: action === "send-draft" ? "sent" : "cancelled" };
          if (action === "send-draft") {
            const driver = resolveAccount(draft.account);
            call.signal.throwIfAborted();
            drafts.put({ ...draft, state: "sending" });
            call.recordSideEffect("从 " + driver.account.email + " 发送「" + draft.subject + "」");
            try { await driver.sendDraft(draft, call.signal); }
            catch (error) {
              // A send cut short by a restart stays unknown, so the next start cannot send it without Max.
              if (error instanceof NotSent && !call.signal.aborted) {
                drafts.put(draft);
                throw new Error(`「${draft.subject}」没有发出：${error.message}。草稿还在，可以再确认一次。`);
              }
              const unknown: SavedDraft = { ...draft, state: "unknown" };
              drafts.put(unknown);
              throw new Error(decisionStatus(unknown));
            }
          }
          drafts.put(done);
          call.present(decisionStatus(done)!);
          return done;
        },
      });
    }

    // App HTTP routes under /v1/plugins/mail/*
    ctx.route("GET", "/accounts", async () => {
      const accounts = await Promise.all([...drivers.values()].map(async d => ({
        alias: d.account.alias,
        email: d.account.email,
        provider: d.account.provider,
        authorized: d instanceof GmailDriver ? await d.hasToken() : await d.hasSecret(),
      })));
      return { accounts, gmailClientConfigured: Boolean(client.clientId && client.clientSecret) };
    });

    ctx.route("POST", "/oauth/client", async request => {
      request.requireLocal();
      const input = await request.body() as { installed?: { client_id?: unknown; client_secret?: unknown } } | null;
      const id = str(input?.installed?.client_id), secret = str(input?.installed?.client_secret);
      if (!id || !secret || /[\s\p{Cc}]/u.test(id) || /[\s\p{Cc}]/u.test(secret) || secret === "***") {
        throw new Error("请选择从 Google Cloud 下载的「桌面应用」OAuth 客户端 JSON 文件。");
      }
      // Google supplies other URLs in the export. Dou owns its OAuth endpoints.
      await ctx.saveConfig(current => {
        if (str(current.gmailClientId) && str(current.gmailClientSecret)) throw new Error("这台主 Mac 已设置 Gmail 客户端，可以直接连接账号。");
        return { ...current, gmailClientId: id, gmailClientSecret: secret };
      });
      return { ok: true };
    });

    // Connects a Gmail account from the apps: the browser opens Google's consent page, and whichever address Max picks
    // there is added, or authorized again if it is already here. Runs on the primary Mac, where Google's redirect lands.
    ctx.route("POST", "/oauth/start", async () => {
      const aliasFor = (email: string) => {
        for (const d of drivers.values()) if (d instanceof GmailDriver && d.account.email.toLowerCase() === email.toLowerCase()) return d.account.alias;
        const base = email.split("@")[0]!.toLowerCase().replace(/[^a-z0-9._-]+/gu, "-").replace(/^[^a-z0-9]+/u, "").slice(0, 28) || "gmail";
        let alias = base;
        for (let n = 2; drivers.has(alias); n++) alias = `${base}-${n}`;
        return alias;
      };
      const session = await startGmailLoopbackAuth({
        client, alias: aliasFor, dataDir: ctx.dataDir,
        async saveAccount({ email, alias }) {
          // Saving a new account reloads this plugin. Keep this callback alive to deliver its result to the browser.
          activeAuthSessions.delete(session.close);
          if (drivers.has(alias)) return true;
          let reconnecting = false;
          await ctx.saveConfig(current => {
            const accounts = (current.accounts ?? []) as MailAccountEntry[];
            const existing = accounts.find(account => account.alias.toLowerCase() === alias);
            if (existing && (existing.provider !== "gmail" || existing.email.toLowerCase() !== email.toLowerCase())) {
              throw new Error("这个邮箱简称已经被使用，请重新连接。");
            }
            reconnecting = Boolean(existing);
            return existing ? current : { ...current, accounts: [...accounts, { alias, email, provider: "gmail" }] };
          });
          return reconnecting;
        },
      });
      activeAuthSessions.add(session.close);
      void session.waitForResult().catch(() => {}).finally(() => activeAuthSessions.delete(session.close));
      return { authUrl: session.authUrl };
    });
  },
};
