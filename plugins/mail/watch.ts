import { createHash } from "node:crypto";
import { chmodSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import type { PluginContext } from "../../src/plugins.ts";
import type { GmailDriver } from "./gmail.ts";

// `cursor` is the provider's position after the last check; empty until the first check that reached the mailbox.
type Watch = { account: string; mailbox: string; cursor: string };

// The mailbox an alias names. An alias later pointed at another mailbox never inherits the watch.
function identity({ account }: GmailDriver) {
  return JSON.stringify([account.provider, account.email.toLowerCase(), account.apiBase ?? ""]);
}

const key = (...parts: string[]) => "m-" + createHash("sha256").update(parts.join("\n")).digest("hex").slice(0, 24);

// Dou tells Max of each new message in a mailbox he asked it to watch, sender and subject, as a notice in his conversation,
// in the apps and on Feishu. A watch belongs to Dou, not to a channel (Max, 2026-12-15: none of the entrances in use could
// name a channel, so all three of his requests to watch mail came to nothing).
export function mountMailWatch(ctx: PluginContext, drivers: Map<string, GmailDriver>, resolve: (name: unknown) => GmailDriver) {
  // The offline configuration CLI mounts plugins too. Only the running Core owns a workspace's watches.
  const core = ctx.core;
  if (!core) return;
  const { stateDir, notify } = core;
  const file = join(stateDir, "mail-watch.sqlite");
  const db = new DatabaseSync(file);
  chmodSync(file, 0o600);
  // Watches kept per channel until 2026-12-15 become Dou's, one per mailbox, an active one first.
  if (db.prepare("SELECT 1 FROM pragma_table_info('watches') WHERE name='topic'").get()) {
    db.exec(`ALTER TABLE watches RENAME TO channel_watches;
      CREATE TABLE watches (account TEXT PRIMARY KEY, mailbox TEXT NOT NULL, cursor TEXT NOT NULL, active INTEGER NOT NULL);
      INSERT OR IGNORE INTO watches SELECT account, mailbox, cursor, active FROM channel_watches ORDER BY active DESC;
      DROP TABLE channel_watches;`);
  }
  db.exec("CREATE TABLE IF NOT EXISTS watches (account TEXT PRIMARY KEY, mailbox TEXT NOT NULL, cursor TEXT NOT NULL, active INTEGER NOT NULL)");
  const lifetime = new AbortController();

  function watches() {
    return db.prepare("SELECT account, json_extract(mailbox,'$[1]') AS email, active FROM watches ORDER BY account").all()
      .map(row => ({ account: row.account, email: row.email, active: Boolean(row.active) }));
  }

  async function check(watch: Watch) {
    const { account, mailbox, cursor } = watch;
    const driver = drivers.get(account);
    const email = JSON.parse(mailbox)[1];
    if (!driver || identity(driver) !== mailbox) {
      db.prepare("UPDATE watches SET active=0 WHERE account=?").run(account);
      return notify(key(mailbox, "changed"), `${email} 的邮箱设置改了，不再提醒它的新邮件。还需要的话，再告诉我一次。`);
    }
    const signal = AbortSignal.any([lifetime.signal, AbortSignal.timeout(60_000)]);
    const changes = cursor ? await driver.inboxChanges(cursor, signal) : { cursor: await driver.inboxCursor(signal), messages: [] };
    // A pause or a new start while the provider answered makes this answer stale.
    if (lifetime.signal.aborted || db.prepare("SELECT cursor FROM watches WHERE account=? AND active=1").get(account)?.cursor !== cursor) return;
    // Notices are keyed, so a check repeated after a crash between the two steps says nothing twice.
    if (changes.reset) notify(key(mailbox, "reset", changes.cursor), `${email} 的邮箱没能提供上次以来的完整记录，这段时间的新邮件可能有遗漏。`);
    for (const { id, from, subject } of changes.messages) notify(key(mailbox, id), `新邮件 · ${email}\n${from}\n${subject}`);
    db.prepare("UPDATE watches SET cursor=? WHERE account=? AND cursor=?").run(changes.cursor, account, cursor);
  }

  const cadence = Math.max(100, Number(process.env.DOU_MAIL_WATCH_POLL_MS) || 60_000);
  let timer: ReturnType<typeof setTimeout> | undefined;
  function schedule() {
    if (timer || lifetime.signal.aborted || !db.prepare("SELECT 1 FROM watches WHERE active=1").get()) return;
    timer = setTimeout(async () => {
      const active = db.prepare("SELECT account, mailbox, cursor FROM watches WHERE active=1").all() as Watch[];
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
    description: "Tell the user about new inbox mail (sender and subject) from a mailbox they named, from now on, in their conversation, the apps and Feishu. Pause on request: the named mailbox, or every watched mailbox when none is named. List shows the watched mailboxes.",
    usage: "dou-tool mail watch --mode start|pause|resume|list [--account <alias or email>]",
    async execute(args, call) {
      const mode = args.mode;
      if (mode === "list") return { watches: watches() };
      if (mode === "pause") {
        const raw = typeof args.account === "string" ? args.account.trim().toLowerCase() : "";
        // A removed account may still be named by its saved alias.
        const account = raw && (watches().some(w => w.account === raw) ? raw : resolve(raw).account.alias);
        const paused = db.prepare("UPDATE watches SET active=0 WHERE active=1" + (account ? " AND account=?" : ""))
          .run(...account ? [account] : []).changes;
        if (paused) call.recordSideEffect(account ? `暂停 ${account} 的新邮件提醒` : "暂停所有新邮件提醒");
        call.present(paused ? (account ? `已暂停 ${account} 的新邮件提醒。` : "已暂停所有新邮件提醒。") : "没有正在提醒的对应邮箱。");
        return { watches: watches() };
      }
      if (mode !== "start" && mode !== "resume") throw new Error("请选择开始、暂停、恢复或查看提醒。");
      if (typeof args.account !== "string" || !args.account.trim()) throw new Error("请告诉我想关注哪个邮箱。");
      const driver = resolve(args.account);
      const watch = { account: driver.account.alias, mailbox: identity(driver), cursor: "" };
      const previous = db.prepare("SELECT mailbox, active FROM watches WHERE account=?").get(watch.account);
      if (!previous?.active || previous.mailbox !== watch.mailbox) {
        call.recordSideEffect(`开启 ${driver.account.email} 的新邮件提醒`);
        db.prepare("INSERT OR REPLACE INTO watches VALUES (?,?,?,1)").run(watch.account, watch.mailbox, watch.cursor);
        // Take the mailbox's position now, so Max hears of mail from this moment on.
        await check(watch).catch(() => {});
        lifetime.signal.throwIfAborted();
        schedule();
      }
      const started = db.prepare("SELECT cursor FROM watches WHERE account=? AND active=1").get(watch.account)?.cursor;
      call.present(started ? `${driver.account.email} 有新邮件会提醒你，只显示发件人和主题。`
        : `已记下要关注 ${driver.account.email}，但现在连不上这个邮箱。连上后，会提醒你从那时起收到的新邮件。`);
      return { watches: watches() };
    },
  });
  ctx.effect(() => { lifetime.abort(); clearTimeout(timer); db.close(); });
  schedule();
}
