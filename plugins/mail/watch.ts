import { randomUUID } from "node:crypto";
import { chmodSync, existsSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import type { PluginContext } from "../../src/plugins.ts";
import type { GmailDriver } from "./gmail.ts";
import type { ImapDriver } from "./imap.ts";

type Driver = GmailDriver | ImapDriver;
type Subscription = { topic: string; account: string; mailbox: string; cursor: string; version: string };
const connectionError = "暂时连不上邮箱。恢复连接后会继续检查。";
const historyGap = "邮箱已无法提供上次断开后的完整记录。这段时间可能有遗漏。";
const sameSecond = "邮箱的收件时间只精确到秒，和订阅请求同一秒、无法确定先后的邮件已略过。";

function identity({ account }: Driver) {
  return JSON.stringify([account.provider, account.email.toLowerCase(),
    ...(account.provider === "imap" ? [account.host.toLowerCase(), account.port ?? 993, account.username ?? account.email]
      : [account.apiBase ?? ""])]);
}

export function mountMailWatch(ctx: PluginContext, drivers: Map<string, Driver>, resolve: (name: unknown) => Driver) {
  // The offline configuration CLI mounts plugins too. Only the running Core owns a workspace's watches.
  const channels = ctx.channels;
  if (!channels) return;
  const { stateDir, hasTopic } = channels;
  const file = join(stateDir, "mail-watch.sqlite");
  let db: DatabaseSync | undefined;
  function database() {
    if (db) return db;
    const connection = new DatabaseSync(file);
    try {
      chmodSync(file, 0o600);
      connection.exec(`
        CREATE TABLE IF NOT EXISTS subscriptions (
          topic TEXT, account TEXT, mailbox TEXT NOT NULL, cursor TEXT NOT NULL, version TEXT NOT NULL,
          active INTEGER NOT NULL, status TEXT, gap TEXT, PRIMARY KEY (topic, account)
        );
        CREATE TABLE IF NOT EXISTS messages (
          id INTEGER PRIMARY KEY, topic TEXT NOT NULL, mailbox TEXT NOT NULL, source TEXT NOT NULL,
          at TEXT NOT NULL, sender TEXT NOT NULL, subject TEXT NOT NULL, UNIQUE (topic, mailbox, source)
        );
        CREATE INDEX IF NOT EXISTS channel_arrivals ON messages (topic, at, id);
      `);
    } catch (error) { connection.close(); throw error; }
    db = connection;
    return db;
  }

  function requireTopic(topic?: string | null) {
    if (!topic || !hasTopic(topic)) throw new Error("请先在「新邮件提醒」中打开一个频道。");
    return topic;
  }

  function subscriptions(topic: string) {
    return db?.prepare("SELECT account, json_extract(mailbox,'$[1]') AS email, active, status, gap FROM subscriptions WHERE topic=? ORDER BY account").all(topic)
      .map(row => ({ account: row.account, email: row.email, active: Boolean(row.active),
        ...(row.status || row.gap ? { status: [row.status, row.gap].filter(Boolean).join(" ") } : {}) })) ?? [];
  }

  ctx.route("GET", "/watch", ({ query }) => {
    const topic = requireTopic(query.get("topic"));
    const before = query.get("before");
    if (before !== null && !/^[1-9]\d{0,15}$/u.test(before)) throw new Error("无法读取这页邮件提醒。");
    const earlier = before ? "AND (at, id) < (SELECT at, id FROM messages WHERE topic=? AND id=?)" : "";
    const messages = db?.prepare(`SELECT CAST(id AS TEXT) AS id, at, sender AS "from", subject FROM messages
      WHERE topic=? ${earlier} ORDER BY at DESC, messages.id DESC LIMIT 101`).all(topic, ...(before ? [topic, before] : [])) ?? [];
    const more = messages.length > 100;
    if (more) messages.pop();
    return { subscriptions: subscriptions(topic), messages, ...(more ? { next: messages.at(-1)!.id } : {}) };
  });

  const lifetime = new AbortController();
  const requests = new Set<{ topic: string; account: string; controller: AbortController }>();
  function request(topic: string, account: string) {
    const current = { topic, account, controller: new AbortController() };
    requests.add(current);
    return {
      signal: AbortSignal.any([current.controller.signal, lifetime.signal]),
      finish: () => requests.delete(current),
    };
  }
  const cadence = Math.max(100, Number(process.env.DOU_MAIL_WATCH_POLL_MS) || 60_000);
  let timer: ReturnType<typeof setTimeout> | undefined;
  let polling = false;

  async function poll(row: Subscription, starting = false) {
    const store = database();
    const matches = " WHERE topic=? AND account=? AND version=? AND active=1";
    const keys = [row.topic, row.account, row.version];
    const driver = drivers.get(row.account);
    if (!hasTopic(row.topic)) {
      store.prepare("DELETE FROM subscriptions WHERE topic=?").run(row.topic);
      store.prepare("DELETE FROM messages WHERE topic=?").run(row.topic);
      return;
    }
    if (!driver || [...requests].some(r => r.topic === row.topic && r.account === row.account && !r.controller.signal.aborted)) return;
    let cursor = row.cursor;
    const current = request(row.topic, row.account);
    try {
      // Bound each turn so a large backlog doesn't hold up the next check of other accounts.
      for (let page = 0; page < (starting ? 1 : 10); page++) {
        const result = await driver.inboxChanges(cursor, AbortSignal.any([current.signal, AbortSignal.timeout(starting ? 3_000 : 60_000)]));
        if (current.signal.aborted || !hasTopic(row.topic)) return;
        store.exec("BEGIN IMMEDIATE");
        try {
          // A pause or a new baseline while awaiting the provider invalidates this whole page.
          const updated = store.prepare("UPDATE subscriptions SET cursor=?, status=NULL, gap=coalesce(?,gap)" + matches + " AND cursor=?")
            .run(result.cursor, result.reset ? historyGap : result.uncertainStart ? sameSecond : null, ...keys, cursor);
          if (updated.changes) {
            const insert = store.prepare(`INSERT INTO messages (topic,mailbox,source,at,sender,subject) VALUES (?,?,?,?,?,?)
              ON CONFLICT (topic,mailbox,source) DO NOTHING`);
            const checkedAt = Date.now();
            for (const m of result.messages) insert.run(row.topic, row.mailbox, m.id, new Date(m.at ?? checkedAt).toISOString(), m.from, m.subject);
          }
          store.exec("COMMIT");
          if (!updated.changes || !result.more) return;
        } catch (error) { store.exec("ROLLBACK"); throw error; }
        cursor = result.cursor;
      }
    } catch {
      if (!current.signal.aborted) store.prepare("UPDATE subscriptions SET status=?" + matches).run(connectionError, ...keys);
    } finally { current.finish(); }
  }

  function schedule() {
    if (timer || polling || lifetime.signal.aborted || !db?.prepare("SELECT 1 FROM subscriptions WHERE active=1 LIMIT 1").get()) return;
    timer = setTimeout(async () => {
      timer = undefined;
      polling = true;
      try {
        const active = database().prepare("SELECT * FROM subscriptions WHERE active=1").all() as Subscription[];
        await Promise.all(active.map(row => poll(row)));
      } catch { console.error("Dou could not update mail subscriptions."); }
      finally { polling = false; schedule(); }
    }, cadence);
    timer.unref();
  }

  ctx.action("watch", {
    description: "Manage new inbox mail in this channel. Start only for a mailbox the user named. For joined messages use the first part that made both the request and mailbox clear. Pause this channel on request (all its mailboxes when none is named). Resume from now. List returns subscriptions only.",
    usage: "dou-tool mail watch --mode start|pause|resume|list [--account <alias or email>] [--request-part <message number>]",
    async execute(args, call) {
      const topic = requireTopic(call.topic);
      const mode = args.mode;
      if (mode === "list") return { subscriptions: subscriptions(topic) };
      if (mode === "pause") {
        const raw = typeof args.account === "string" ? args.account.trim() : "";
        // A removed account may still be named by its saved alias.
        const account = raw && (subscriptions(topic).some(s => s.account === raw.toLowerCase()) ? raw.toLowerCase() : resolve(raw).account.alias);
        if (subscriptions(topic).some(s => s.active && (!account || s.account === account))) {
          call.recordSideEffect(account ? `暂停 ${account} 的频道邮件提醒` : "暂停这个频道的邮件提醒");
        }
        for (const item of requests) if (item.topic === topic && (!account || item.account === account)) item.controller.abort();
        const changed = db?.prepare("UPDATE subscriptions SET active=0, status=NULL WHERE active=1 AND topic=?" + (account ? " AND account=?" : ""))
          .run(topic, ...(account ? [account] : [])).changes;
        call.present(changed ? (account ? `已暂停这个频道里 ${account} 的新邮件提醒。` : "已暂停这个频道的所有新邮件提醒。") : "这个频道里没有正在接收的对应提醒。");
        return { subscriptions: subscriptions(topic) };
      }
      if (mode !== "start" && mode !== "resume") throw new Error("请选择开始、暂停、恢复或查看订阅。");
      if (typeof args.account !== "string" || !args.account.trim()) throw new Error("请告诉我想关注哪个邮箱。");
      const driver = resolve(args.account);
      const account = driver.account.alias;
      const mailbox = identity(driver);
      const previous = db?.prepare("SELECT mailbox, active FROM subscriptions WHERE topic=? AND account=?").get(topic, account);
      if (!previous?.active || mailbox !== previous.mailbox) {
        const row = { topic, account, mailbox, cursor: `since:${call.requestedAt(args["request-part"])}`, version: randomUUID() };
        call.recordSideEffect(`开启 ${driver.account.email} 的频道邮件提醒`);
        database().prepare(`INSERT OR REPLACE INTO subscriptions (topic, account, mailbox, cursor, version, active, status)
          VALUES (?,?,?,?,?,1,?)`).run(topic, account, mailbox, row.cursor, row.version, "正在连接邮箱。");
        schedule();
        // The request survives an unavailable provider or a restart before its first reply.
        await poll(row, true);
      }
      call.signal.throwIfAborted();
      lifetime.signal.throwIfAborted();
      const sub = database().prepare("SELECT active, cursor FROM subscriptions WHERE topic=? AND account=?").get(requireTopic(topic), account);
      if (!sub?.active) call.present(`这个频道里 ${driver.account.email} 的新邮件提醒已暂停。`);
      else if (/^since:\d+$/u.test(String(sub.cursor))) {
        call.present(`已记下要在这里关注 ${driver.account.email}。连上邮箱后，会补查从你指定它起收到的来信。`);
      } else call.present(`会在这个频道提醒你 ${driver.account.email} 的新邮件，只显示发件人和主题。`);
      return { subscriptions: subscriptions(topic) };
    },
  });
  ctx.effect(() => { lifetime.abort(); clearTimeout(timer); db?.close(); });
  if (existsSync(file)) {
    const store = database();
    for (const row of store.prepare("SELECT * FROM subscriptions WHERE active=1").all() as Subscription[]) {
      const driver = drivers.get(row.account);
      if (!driver || identity(driver) !== row.mailbox) {
        store.prepare("UPDATE subscriptions SET active=0, status=? WHERE topic=? AND account=?")
          .run("原邮箱的设置已更改。请重新指定要关注的邮箱。", row.topic, row.account);
      }
    }
    schedule();
  }
}
