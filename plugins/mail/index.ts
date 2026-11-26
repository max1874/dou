import { readFileSync } from "node:fs";
import { join } from "node:path";
import { PluginSetupError, type DouPlugin } from "../../src/plugins.ts";
import { GmailDriver, startGmailLoopbackAuth, writeAtomicJson } from "./gmail.ts";
import type { GmailAccountConfig, GmailOAuthClient, MailDraftResult, MailSummary } from "./gmail.ts";
import { ImapDriver } from "./imap.ts";
import type { ImapAccountConfig } from "./imap.ts";

export type MailAccountEntry = GmailAccountConfig | ImapAccountConfig;

export type MailPluginConfig = {
  gmailClientId: string;
  gmailClientSecret: string;
  accounts: MailAccountEntry[];
};

type AnyDriver = GmailDriver | ImapDriver;

type PendingDraft = Pick<MailDraftResult, "account" | "draftId" | "to" | "subject" | "body"> & { savedAt: string };

const draftSavedNote = "Draft saved. Show sender, recipient, subject, and full body to the user and wait for explicit " +
  "confirmation before send-draft; in that later message `dou-tool mail drafts` gives this draft's id again.";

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
      clientId: config.gmailClientId,
      clientSecret: config.gmailClientSecret,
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

    // Structural prompt-injection & send guard enforced in Dou Core across every peer harness:
    // a task that read external email OR created/updated a draft can NEVER send in the same task.
    const readTasks = new Set<number>();
    const draftTasks = new Map<string, number>();
    const activeAuthSessions = new Set<() => void>();

    function trackRead(taskId: number) {
      readTasks.add(taskId);
      if (readTasks.size > 200) {
        const oldest = readTasks.values().next().value;
        if (oldest !== undefined) readTasks.delete(oldest);
      }
    }

    // Drafts Dou saved that Max has not yet told it to send. A draft's id lives only in the task that made it, so
    // without this list "send it" in his next message has to search and read mail to find the draft, which trips the
    // send guard. Kept on disk so a restart between the two messages loses nothing.
    const pendingFile = join(ctx.dataDir, "pending-drafts.json");
    let pending: PendingDraft[] = [];
    try { pending = JSON.parse(readFileSync(pendingFile, "utf8")); } catch {}

    async function rememberDraft(account: string, draft: MailDraftResult, taskId: number) {
      draftTasks.set(`${account}:${draft.draftId}`, taskId);
      if (draftTasks.size > 200) {
        const oldest = draftTasks.keys().next().value;
        if (oldest !== undefined) draftTasks.delete(oldest);
      }
      const { draftId, to, subject, body } = draft;
      pending = [...pending.filter(p => p.account !== account || p.draftId !== draftId),
        { account, draftId, to, subject, body, savedAt: new Date().toISOString() }].slice(-50);
      await writeAtomicJson(pendingFile, pending);
    }

    ctx.effect(() => {
      for (const close of activeAuthSessions) close();
      activeAuthSessions.clear();
      readTasks.clear();
      draftTasks.clear();
    });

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
        trackRead(callCtx.taskId);
        return driver instanceof GmailDriver
          ? await driver.read(id, maxChars, callCtx.signal)
          : await driver.read(id, maxChars);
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
        await rememberDraft(driver.account.alias, draft, callCtx.taskId);
        return { ...draft, note: draftSavedNote };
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
        await rememberDraft(driver.account.alias, draft, callCtx.taskId);
        return { ...draft, note: draftSavedNote };
      },
    });

    ctx.action("update-draft", {
      description: "Update an existing draft before sending",
      usage: 'dou-tool mail update-draft --account <alias> --draft-id <draftId> --body "<new body>" [--to <addr>] [--subject "<subject>"]',
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const draftId = str(args["draft-id"] ?? args.draftId ?? args.id);
        const body = str(args.body);
        if (!draftId || !body) throw new Error("update-draft requires --draft-id and --body");
        const draft = driver instanceof GmailDriver
          ? await driver.updateDraft(draftId, { to: str(args.to), cc: str(args.cc), subject: str(args.subject), body }, callCtx.signal)
          : await driver.updateDraft(draftId, { to: str(args.to), cc: str(args.cc), subject: str(args.subject), body });
        await rememberDraft(driver.account.alias, draft, callCtx.taskId);
        return draft;
      },
    });

    ctx.action("drafts", {
      description: "List the drafts Dou saved that wait for the user's go-ahead; find the draft to send here, never by searching or reading mail",
      usage: "dou-tool mail drafts [--account <alias>]",
      readonly: true,
      async execute(args) {
        const account = str(args.account) && resolveAccount(args.account).account.alias;
        return { drafts: pending.filter(p => !account || p.account === account) };
      },
    });

    ctx.action("send-draft", {
      description: "Send an already-confirmed draft (blocked in any task that read external email or just created/updated the draft)",
      usage: "dou-tool mail send-draft --account <alias> --draft-id <draftId>",
      readonly: false,
      async execute(args, callCtx) {
        const driver = resolveAccount(args.account);
        const draftId = str(args["draft-id"] ?? args.draftId ?? args.id);
        if (!draftId) throw new Error("send-draft requires --account and --draft-id");
        if (readTasks.has(callCtx.taskId)) {
          throw new Error(
            "Blocked by mail security guard: cannot send email in the same task that read external email. " +
            "Show the draft to the user and ask for explicit confirmation in their next message; " +
            "then take its id from `dou-tool mail drafts` and send without searching or reading mail.",
          );
        }
        const key = `${driver.account.alias}:${draftId}`;
        if (draftTasks.get(key) === callCtx.taskId) {
          throw new Error(
            "Blocked by mail security guard: cannot create/edit and send a draft in the same task. " +
            "Show the draft to the user and wait for explicit confirmation in their next message; " +
            "then take its id from `dou-tool mail drafts`.",
          );
        }
        // Max reads this if a restart interrupts the send; the draft id is in the trace's dou-tool call.
        callCtx.recordSideEffect(`从 ${driver.account.email} 发一封邮件`);
        const sent = driver instanceof GmailDriver
          ? await driver.sendDraft(draftId, callCtx.signal)
          : await driver.sendDraft(draftId);
        pending = pending.filter(p => p.account !== driver.account.alias || p.draftId !== draftId);
        await writeAtomicJson(pendingFile, pending);
        return sent;
      },
    });

    // App HTTP routes under /v1/plugins/mail/*
    ctx.route("GET", "/accounts", async () => {
      const accounts = await Promise.all([...drivers.values()].map(async d => ({
        alias: d.account.alias,
        email: d.account.email,
        provider: d.account.provider,
        authorized: d instanceof GmailDriver ? await d.hasToken() : await d.hasSecret(),
      })));
      return { accounts };
    });

    // Connects a Gmail account from the apps: the browser opens Google's consent page, and whichever address Max picks
    // there is added, or authorized again if it is already here. Runs on the primary Mac, where Google's redirect lands.
    ctx.route("POST", "/oauth/start", async () => {
      const aliasFor = (email: string) => {
        for (const d of drivers.values()) if (d.account.email.toLowerCase() === email.toLowerCase()) return d.account.alias;
        const base = email.split("@")[0]!.toLowerCase().replace(/[^a-z0-9._-]+/gu, "-").replace(/^[^a-z0-9]+/u, "").slice(0, 28) || "gmail";
        let alias = base;
        for (let n = 2; drivers.has(alias); n++) alias = `${base}-${n}`;
        return alias;
      };
      const session = await startGmailLoopbackAuth({ client, alias: aliasFor, dataDir: ctx.dataDir });
      activeAuthSessions.add(session.close);
      session.waitForResult()
        .finally(() => activeAuthSessions.delete(session.close))
        .then(
          ({ email, alias }) => drivers.has(alias)
            ? undefined
            : ctx.saveConfig({ ...config, accounts: [...(config.accounts ?? []), { alias, email, provider: "gmail" }] }),
          () => {}, // the auth flow has logged why
        )
        .catch(error => console.error("Dou could not save the new Gmail account:", error instanceof Error ? error.message : String(error)));
      return { authUrl: session.authUrl };
    });
  },
};
