import { createHash } from "node:crypto";
import { chmodSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import type { PluginContext } from "../../src/plugins.ts";
import type { GmailDriver } from "./gmail.ts";
import type { ImapDriver } from "./imap.ts";

type Driver = GmailDriver | ImapDriver;
// `cursor` is the provider's position after the last check; empty until the first check that reached the mailbox.
type Watch = { topic: string; account: string; mailbox: string; cursor: string };

// The mailbox an alias names. An alias later pointed at another mailbox never inherits the subscription.
function identity({ account }: Driver) {
  return JSON.stringify([account.provider, account.email.toLowerCase(),
    ...(account.provider === "imap" ? [account.host.toLowerCase(), account.port ?? 993, account.username ?? account.email]
      : [account.apiBase ?? ""])]);
}

const key = (...parts: string[]) => "m-" + createHash("sha256").update(parts.join("\n")).digest("hex").slice(0, 24);

// A channel subscribed to a mailbox hears of each new message, sender and subject, as a notice in its own conversation.
export function mountMailWatch(ctx: PluginContext, drivers: Map<string, Driver>, resolve: (name: unknown) => Driver) {
  // The offline configuration CLI mounts plugins too. Only the running Core owns a workspace's watches.
  const channels = ctx.channels;
  if (!channels) return;
  const { stateDir, hasTopic, notify } = channels;
  const file = join(stateDir, "mail-watch.sqlite");
  const db = new DatabaseSync(file);
  chmodSync(file, 0o600);
  db.exec(`CREATE TABLE IF NOT EXISTS watches (
    topic TEXT, account TEXT, mailbox TEXT NOT NULL, cursor TEXT NOT NULL, active INTEGER NOT NULL, PRIMARY KEY (topic, account))`);
  // Subscriptions from before 2026-12-02 kept their own message list; they carry on from now.
  if (db.prepare("SELECT 1 FROM sqlite_master WHERE name='subscriptions'").get()) {
    db.exec(`INSERT OR IGNORE INTO watches SELECT topic, account, mailbox, '', active FROM subscriptions;
      DROP TABLE subscriptions; DROP TABLE IF EXISTS messages;`);
  }
  const lifetime = new AbortController();

  function requireTopic(topic?: string) {
    if (!topic || !hasTopic(topic)) throw new Error("邮件提醒要在一个频道里设置，请在频道里再说一次。");
    return topic;
  }

  function subscriptions(topic: string) {
    return db.prepare("SELECT account, json_extract(mailbox,'$[1]') AS email, active FROM watches WHERE topic=? ORDER BY account").all(topic)
      .map(row => ({ account: row.account, email: row.email, active: Boolean(row.active) }));
  }

  async function check(watch: Watch) {
    const { topic, account, mailbox, cursor } = watch;
    if (!hasTopic(topic)) return void db.prepare("DELETE FROM watches WHERE topic=?").run(topic);
    const driver = drivers.get(account);
    const email = JSON.parse(mailbox)[1];
    if (!driver || identity(driver) !== mailbox) {
      db.prepare("UPDATE watches SET active=0 WHERE topic=? AND account=?").run(topic, account);
      return notify(topic, key(topic, mailbox, "changed"), `${email} 的邮箱设置改了，这个频道不再提醒它的新邮件。还需要的话，再告诉我一次。`);
    }
    const signal = AbortSignal.any([lifetime.signal, AbortSignal.timeout(60_000)]);
    const changes = cursor ? await driver.inboxChanges(cursor, signal) : { cursor: await driver.inboxCursor(signal), messages: [] };
    // A pause or a new start while the provider answered makes this answer stale.
    if (lifetime.signal.aborted || db.prepare("SELECT cursor FROM watches WHERE topic=? AND account=? AND active=1").get(topic, account)?.cursor !== cursor) return;
    // Notices are keyed, so a check repeated after a crash between the two steps says nothing twice.
    if (changes.reset) notify(topic, key(topic, mailbox, "reset", changes.cursor), `${email} 的邮箱没能提供上次以来的完整记录，这段时间的新邮件可能有遗漏。`);
    for (const { id, from, subject } of changes.messages) notify(topic, key(topic, mailbox, id), `新邮件 · ${email}\n${from}\n${subject}`);
    db.prepare("UPDATE watches SET cursor=? WHERE topic=? AND account=? AND cursor=?").run(changes.cursor, topic, account, cursor);
  }

  const cadence = Math.max(100, Number(process.env.DOU_MAIL_WATCH_POLL_MS) || 60_000);
  let timer: ReturnType<typeof setTimeout> | undefined;
  function schedule() {
    if (timer || lifetime.signal.aborted || !db.prepare("SELECT 1 FROM watches WHERE active=1").get()) return;
    timer = setTimeout(async () => {
      const active = db.prepare("SELECT topic, account, mailbox, cursor FROM watches WHERE active=1").all() as Watch[];
      // A mailbox that cannot be reached is tried again at the next check.
      await Promise.all(active.map(watch => check(watch).catch(error => {
        if (!lifetime.signal.aborted) console.error(`Dou could not check ${watch.account} for new mail:`, error instanceof Error ? error.message : error);
      })));
      timer = undefined;
      schedule();
    }, cadence);
    timer.unref();
  }

  ctx.action("watch", {
    description: "Tell this channel about new inbox mail (sender and subject) from a mailbox the user named, from now on. Pause on request: the named mailbox, or every mailbox in this channel when none is named. List shows the channel's subscriptions.",
    usage: "dou-tool mail watch --mode start|pause|resume|list [--account <alias or email>]",
    async execute(args, call) {
      const topic = requireTopic(call.topic);
      const mode = args.mode;
      if (mode === "list") return { subscriptions: subscriptions(topic) };
      if (mode === "pause") {
        const raw = typeof args.account === "string" ? args.account.trim().toLowerCase() : "";
        // A removed account may still be named by its saved alias.
        const account = raw && (subscriptions(topic).some(s => s.account === raw) ? raw : resolve(raw).account.alias);
        const paused = db.prepare("UPDATE watches SET active=0 WHERE active=1 AND topic=?" + (account ? " AND account=?" : ""))
          .run(topic, ...account ? [account] : []).changes;
        if (paused) call.recordSideEffect(account ? `暂停 ${account} 的频道邮件提醒` : "暂停这个频道的邮件提醒");
        call.present(paused ? (account ? `已暂停这个频道里 ${account} 的新邮件提醒。` : "已暂停这个频道的所有新邮件提醒。") : "这个频道里没有正在接收的对应提醒。");
        return { subscriptions: subscriptions(topic) };
      }
      if (mode !== "start" && mode !== "resume") throw new Error("请选择开始、暂停、恢复或查看订阅。");
      if (typeof args.account !== "string" || !args.account.trim()) throw new Error("请告诉我想关注哪个邮箱。");
      const driver = resolve(args.account);
      const watch = { topic, account: driver.account.alias, mailbox: identity(driver), cursor: "" };
      const previous = db.prepare("SELECT mailbox, active FROM watches WHERE topic=? AND account=?").get(topic, watch.account);
      if (!previous?.active || previous.mailbox !== watch.mailbox) {
        call.recordSideEffect(`开启 ${driver.account.email} 的频道邮件提醒`);
        db.prepare("INSERT OR REPLACE INTO watches VALUES (?,?,?,?,1)").run(watch.topic, watch.account, watch.mailbox, watch.cursor);
        // Take the mailbox's position now, so the channel hears of mail from this moment on.
        await check(watch).catch(() => {});
        lifetime.signal.throwIfAborted();
        schedule();
      }
      const started = db.prepare("SELECT cursor FROM watches WHERE topic=? AND account=? AND active=1").get(topic, watch.account)?.cursor;
      call.present(started ? `会在这个频道提醒你 ${driver.account.email} 的新邮件，只显示发件人和主题。`
        : `已记下要在这里关注 ${driver.account.email}，但现在连不上这个邮箱。连上后，会提醒你从那时起收到的新邮件。`);
      return { subscriptions: subscriptions(topic) };
    },
  });
  ctx.effect(() => { lifetime.abort(); clearTimeout(timer); db.close(); });
  schedule();
}
