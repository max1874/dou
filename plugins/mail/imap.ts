import { randomBytes } from "node:crypto";
import { chmod, mkdir, readFile, rename, unlink, writeFile } from "node:fs/promises";
import { connect as tcpConnect } from "node:net";
import type { Socket } from "node:net";
import { dirname, join } from "node:path";
import { connect as tlsConnect } from "node:tls";
import {
  buildRfc2822Message,
  MailRejected,
  normalizeDraft,
  parseMimeMessage,
  wrapUntrustedEmail,
} from "./sanitize.ts";
import type { InboxChanges, MailDetail, MailDraftResult, MailSummary } from "./gmail.ts";

export type ImapAccountConfig = {
  alias: string;
  email: string;
  provider: "imap";
  host: string;
  port?: number;
  smtpHost: string;
  smtpPort?: number;
  username?: string;
  // TLS is always on by default; plain TCP is allowed strictly for 127.0.0.1/localhost mock tests.
  tls?: boolean;
};

type StoredImapSecret = { password: string };

function imapQuote(value: string): string {
  return `"${value.replace(/\\/gu, "\\\\").replace(/"/gu, '\\"')}"`;
}

async function writeAtomicJson(file: string, data: unknown): Promise<void> {
  await mkdir(dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  await writeFile(tmp, JSON.stringify(data, null, 2) + "\n", { mode: 0o600 });
  await chmod(tmp, 0o600).catch(() => {});
  await rename(tmp, file);
}

// Minimal RFC 3501 IMAP4rev1 client with exact literal `{N}\r\n` framing.
class ImapClient {
  readonly #socket: Socket;
  #buf: Buffer = Buffer.alloc(0);
  #tagSeq = 0;
  #waiters: (() => void)[] = [];
  #closed = false;
  #error: Error | undefined;

  private constructor(socket: Socket) {
    this.#socket = socket;
    socket.on("data", (chunk: Buffer) => {
      this.#buf = Buffer.concat([this.#buf, chunk]);
      this.#wake();
    });
    socket.on("error", err => {
      this.#error = err;
      this.#closed = true;
      this.#wake();
    });
    socket.on("close", () => {
      this.#closed = true;
      this.#wake();
    });
  }

  static async connect(host: string, port: number, useTls: boolean, signal?: AbortSignal): Promise<ImapClient> {
    if (!useTls && host !== "127.0.0.1" && host !== "localhost") {
      throw new Error("Plaintext IMAP is only permitted on localhost");
    }
    const socket = await new Promise<Socket>((resolve, reject) => {
      const timer = setTimeout(() => { s.destroy(); reject(new Error(`IMAP connect timeout (${host}:${port})`)); }, 20_000);
      const s = useTls
        ? tlsConnect({ host, port, servername: host, signal }, () => { clearTimeout(timer); resolve(s); })
        : tcpConnect({ host, port, signal }, () => { clearTimeout(timer); resolve(s); });
      s.once("error", err => { clearTimeout(timer); reject(err); });
    });
    const client = new ImapClient(socket);
    const greeting = await client.#readLine();
    if (!greeting.startsWith("* OK")) throw new Error(`Unexpected IMAP greeting: ${greeting}`);
    return client;
  }

  #wake() {
    const list = this.#waiters.splice(0);
    for (const fn of list) fn();
  }

  async #waitData(): Promise<void> {
    if (this.#error) throw this.#error;
    if (this.#closed) throw new Error("IMAP connection closed unexpectedly");
    await new Promise<void>(resolve => this.#waiters.push(resolve));
  }

  async #readLine(): Promise<string> {
    while (true) {
      const idx = this.#buf.indexOf("\r\n");
      if (idx >= 0) {
        const line = this.#buf.subarray(0, idx).toString("latin1");
        this.#buf = this.#buf.subarray(idx + 2);
        return line;
      }
      await this.#waitData();
    }
  }

  async #readBytes(n: number): Promise<Buffer> {
    while (this.#buf.length < n) {
      await this.#waitData();
    }
    const out = this.#buf.subarray(0, n);
    this.#buf = this.#buf.subarray(n);
    return out;
  }

  async command(cmd: string): Promise<{ status: string; lines: string[]; literals: Buffer[] }> {
    const tag = `A${++this.#tagSeq}`;
    this.#socket.write(`${tag} ${cmd}\r\n`);
    const lines: string[] = [];
    const literals: Buffer[] = [];
    while (true) {
      const line = await this.#readLine();
      const litMatch = /\{(\d+)\}$/u.exec(line);
      if (litMatch) {
        const size = Number(litMatch[1]);
        const data = await this.#readBytes(size);
        literals.push(data);
        lines.push(line);
        continue;
      }
      if (line.startsWith(`${tag} `)) {
        const rest = line.slice(tag.length + 1);
        if (!rest.startsWith("OK")) throw new Error(`IMAP error for "${cmd.split(" ")[0]}": ${rest}`);
        return { status: rest, lines, literals };
      }
      lines.push(line);
    }
  }

  async append(mailbox: string, rawMessage: string): Promise<void> {
    const tag = `A${++this.#tagSeq}`;
    const bytes = Buffer.from(rawMessage, "utf8");
    this.#socket.write(`${tag} APPEND ${imapQuote(mailbox)} (\\Draft) {${bytes.length}}\r\n`);
    const cont = await this.#readLine();
    if (!cont.startsWith("+")) throw new Error(`IMAP APPEND rejected: ${cont}`);
    this.#socket.write(bytes);
    this.#socket.write("\r\n");
    while (true) {
      const line = await this.#readLine();
      if (line.startsWith(`${tag} `)) {
        const rest = line.slice(tag.length + 1);
        if (!rest.startsWith("OK")) throw new Error(`IMAP APPEND failed: ${rest}`);
        return;
      }
    }
  }

  async close(): Promise<void> {
    try { await this.command("LOGOUT"); } catch {}
    this.#socket.destroy();
  }
}

// Minimal RFC 5321 SMTPS client (port 465 implicit TLS, AUTH LOGIN).
async function sendViaSmtp(opts: {
  host: string;
  port: number;
  useTls: boolean;
  username: string;
  password: string;
  from: string;
  recipients: string[];
  rawMessage: string;
  signal?: AbortSignal;
}): Promise<void> {
  if (!opts.useTls && opts.host !== "127.0.0.1" && opts.host !== "localhost") {
    throw new MailRejected("SMTP 配置不允许向这台服务器明文发送，邮件尚未提交。");
  }
  const deadline = AbortSignal.timeout(60_000);
  const signal = opts.signal ? AbortSignal.any([opts.signal, deadline]) : deadline;
  if (signal.aborted) throw new MailRejected("邮件在连接 SMTP 前已停止。");
  const socket = await new Promise<Socket>((resolve, reject) => {
    const timer = setTimeout(() => { s.destroy(); reject(new Error(`SMTP connect timeout (${opts.host}:${opts.port})`)); }, 20_000);
    const s = opts.useTls
      ? tlsConnect({ host: opts.host, port: opts.port, servername: opts.host, signal }, () => { clearTimeout(timer); resolve(s); })
      : tcpConnect({ host: opts.host, port: opts.port, signal }, () => { clearTimeout(timer); resolve(s); });
    s.once("error", err => { clearTimeout(timer); reject(err); });
  }).catch(() => { throw new MailRejected("无法连接 SMTP 服务器，邮件尚未提交。"); });

  let buf = "";
  let waiters: (() => void)[] = [];
  let closed = false;
  let sockErr: Error | undefined;
  socket.setEncoding("utf8");
  socket.on("data", chunk => { buf += chunk; const w = waiters; waiters = []; for (const f of w) f(); });
  socket.on("error", err => { sockErr = err; closed = true; const w = waiters; waiters = []; for (const f of w) f(); });
  socket.on("close", () => { closed = true; const w = waiters; waiters = []; for (const f of w) f(); });

  async function readReply(): Promise<number> {
    while (true) {
      let nl = buf.indexOf("\r\n");
      while (nl < 0) {
        if (sockErr) throw sockErr;
        if (closed) throw new Error("SMTP connection closed unexpectedly");
        await new Promise<void>(r => waiters.push(r));
        nl = buf.indexOf("\r\n");
      }
      const line = buf.slice(0, nl);
      buf = buf.slice(nl + 2);
      if (/^\d{3} /u.test(line)) return Number(line.slice(0, 3));
    }
  }

  async function cmd(line: string, expect: number[]): Promise<void> {
    socket.write(line + "\r\n");
    const code = await readReply();
    if (!expect.includes(code)) throw new MailRejected(`SMTP 服务器拒绝了提交正文前的请求（${code}）。`);
  }

  let submitted = false;
  try {
    const greet = await readReply();
    if (greet !== 220) throw new MailRejected(`SMTP 服务器未接受连接（${greet}）。`);
    await cmd("EHLO dou.local", [250]);
    await cmd("AUTH LOGIN", [334]);
    await cmd(Buffer.from(opts.username, "utf8").toString("base64"), [334]);
    await cmd(Buffer.from(opts.password, "utf8").toString("base64"), [235]);
    await cmd(`MAIL FROM:<${opts.from}>`, [250]);
    for (const rcpt of opts.recipients) {
      await cmd(`RCPT TO:<${rcpt}>`, [250, 251]);
    }
    await cmd("DATA", [354]);
    // RFC 5321 dot-stuffing.
    const stuffed = opts.rawMessage.replace(/\r?\n/gu, "\r\n").replace(/^\./gmu, "..");
    submitted = true;
    socket.write(stuffed + "\r\n.\r\n");
    const code = await readReply();
    if (code >= 400 && code < 600) throw new MailRejected(`SMTP 服务器明确拒绝了这封邮件（${code}）。`);
    if (code !== 250) throw new Error(`SMTP 未确认发送结果（${code}）。`);
    // The final DATA reply is the acceptance receipt, even when the peer never answers QUIT.
    socket.write("QUIT\r\n");
  } catch (error) {
    if (!submitted && !(error instanceof MailRejected)) throw new MailRejected("提交邮件正文前，SMTP 连接已中断。");
    throw error;
  } finally {
    socket.destroy();
  }
}

function parseSearchUids(lines: string[]): number[] {
  const uids: number[] = [];
  for (const line of lines) {
    if (line.startsWith("* SEARCH")) {
      for (const tok of line.slice(8).trim().split(/\s+/u)) {
        const n = Number(tok);
        if (Number.isSafeInteger(n) && n > 0) uids.push(n);
      }
    }
  }
  return uids;
}

async function examineInbox(client: ImapClient) {
  const { lines } = await client.command("EXAMINE INBOX");
  const response = lines.join("\n");
  const validity = /\[UIDVALIDITY ([1-9]\d*)\]/iu.exec(response)?.[1];
  const next = Number(/\[UIDNEXT (\d+)\]/iu.exec(response)?.[1]);
  if (!validity || !Number.isSafeInteger(next) || next <= 0) throw new Error("IMAP 没有返回收件箱的 UIDVALIDITY 和 UIDNEXT。");
  const exists = Number(/^\* (\d+) EXISTS$/imu.exec(response)?.[1]);
  return { validity, next, exists };
}

// IMAP4rev1 returns SEARCH; rev2 can return compact UID ranges in ESEARCH instead.
function firstInboxUids(lines: string[], first: number, end: number) {
  const search = lines.find(line => /^\* SEARCH(?:\s|$)/iu.test(line));
  if (search) return parseSearchUids([search.toUpperCase()]).filter(uid => uid >= first && uid < end).sort((a, b) => a - b).slice(0, 21);
  const esearch = lines.find(line => /^\* ESEARCH\b.*\bUID(?:\s|$)/iu.test(line));
  if (!esearch) throw new Error("IMAP 没有返回收件箱的搜索结果。");
  const all = /\bALL ([\d,:]+)/iu.exec(esearch)?.[1];
  if (!all) return [];
  const ranges = all.split(",").map(range => {
    const [a, b = a] = range.split(":").map(Number);
    return [Math.min(a!, b!), Math.max(a!, b!)] as const;
  }).sort((a, b) => a[0] - b[0]);
  const uids = new Set<number>();
  for (const [a, b] of ranges) {
    for (let uid = Math.max(first, a); uid <= b && uid < end && uids.size < 21; uid++) uids.add(uid);
    if (uids.size === 21) break;
  }
  return [...uids];
}

// A plain SEARCH can send every matching UID in one line. Keep each initial search bounded;
// on large mailboxes ESEARCH MIN skips old UIDs without enumerating years of messages.
async function initialInboxWindow(client: ImapClient, first: number, end: number, exists: number, since: number) {
  const window = 4096;
  // SEARCH SINCE ignores the stored timezone. An arrival since the instant may still have yesterday's local date.
  const date = new Date(since - 86_400_000).toUTCString().slice(5, 16).replaceAll(" ", "-");
  const filter = ` SINCE ${date}`;
  if (end - first <= window || exists <= window) return { first, end, filter };
  const capabilities = (await client.command("CAPABILITY")).lines.join(" ");
  if (/\b(?:ESEARCH|IMAP4rev2)\b/iu.test(capabilities)) {
    const { lines } = await client.command(`UID SEARCH RETURN (MIN) UID ${first}:${end - 1}${filter}`);
    const result = lines.find(line => /^\* ESEARCH\b.*\bUID\b/iu.test(line));
    if (!result) throw new Error("IMAP 没有返回收件箱的搜索结果。");
    const min = Number(/\bMIN (\d+)\b/iu.exec(result)?.[1] ?? end);
    if (min < first || min > end) throw new Error("IMAP 返回了范围外的邮件。");
    first = min;
  }
  return { first, end: Math.min(first + window, end), filter };
}

export class ImapDriver {
  readonly account: ImapAccountConfig;
  readonly #secretFile: string;
  readonly #draftsDir: string;

  constructor(account: ImapAccountConfig, dataDir: string) {
    this.account = account;
    this.#secretFile = join(dataDir, "tokens", `${account.alias}.json`);
    this.#draftsDir = join(dataDir, "drafts");
  }

  async hasSecret(): Promise<boolean> {
    try {
      const s = JSON.parse(await readFile(this.#secretFile, "utf8")) as StoredImapSecret;
      return Boolean(s.password);
    } catch {
      return false;
    }
  }

  async savePassword(password: string): Promise<void> {
    await writeAtomicJson(this.#secretFile, { password } satisfies StoredImapSecret);
  }

  async #password(): Promise<string> {
    try {
      const s = JSON.parse(await readFile(this.#secretFile, "utf8")) as StoredImapSecret;
      if (s.password) return s.password;
    } catch {}
    throw new Error(`IMAP account "${this.account.alias}" has no stored authorization password. Run: dou-plugin mail add-imap --alias ${this.account.alias}`);
  }

  async #withImap<T>(fn: (client: ImapClient) => Promise<T>, signal?: AbortSignal): Promise<T> {
    const password = await this.#password();
    const client = await ImapClient.connect(
      this.account.host,
      this.account.port ?? 993,
      this.account.tls ?? true,
      signal,
    );
    try {
      await client.command(`LOGIN ${imapQuote(this.account.username ?? this.account.email)} ${imapQuote(password)}`);
      return await fn(client);
    } finally {
      await client.close();
    }
  }

  async check(): Promise<{ email: string; messages: number }> {
    return this.#withImap(async client => {
      const sel = await client.command("SELECT INBOX");
      const existsLine = sel.lines.find(l => /^\* \d+ EXISTS/iu.test(l));
      const messages = existsLine ? Number(existsLine.split(" ")[1]) : 0;
      return { email: this.account.email, messages };
    });
  }

  async inboxCursor(signal = AbortSignal.timeout(60_000)): Promise<string> {
    return this.#withImap(async client => {
      const { validity, next } = await examineInbox(client);
      return `${validity}:${next}`;
    }, signal);
  }

  async inboxStart(since: number, signal = AbortSignal.timeout(60_000)): Promise<string> {
    if (!Number.isSafeInteger(since) || since < 0 || !Number.isFinite(new Date(since).getTime())) throw new Error("无法读取开始提醒的时间。");
    // Freeze UIDNEXT before acknowledging the watch. Later UIDs do not need a second-precision date comparison.
    return `${await this.inboxCursor(signal)}:${since}:1`;
  }

  async inboxChanges(cursor: string, signal = AbortSignal.timeout(60_000)): Promise<InboxChanges> {
    const pending = /^since:(\d+)$/u.exec(cursor);
    if (pending) return { cursor: await this.inboxStart(Number(pending[1]), signal), messages: [], more: true };
    // Live: validity:next. Initial scan: validity:frozenNext:requestTime:firstUnscanned.
    const position = /^([1-9]\d*):([1-9]\d*)(?::(\d+):([1-9]\d*))?$/u.exec(cursor);
    if (!position) throw new Error("IMAP 的收件进度无法读取。");
    const since = position[3] === undefined ? undefined : Number(position[3]);
    const first = Number(position[4] ?? position[2]);
    return this.#withImap(async client => {
      const { validity, next, exists } = await examineInbox(client);
      if (position[1] !== validity) return { cursor: `${validity}:${next}`, messages: [], more: false, reset: true };
      const end = since === undefined ? next : Number(position[2]);
      if (first > end || end > next) throw new Error("IMAP 的收件进度早于上次记录。");
      const page = since !== undefined && first < end ? await initialInboxWindow(client, first, end, exists, since) : { first, end, filter: "" };
      // Use a fixed upper bound: in IMAP a range ending in * can include the last OLD message.
      const uids = page.first < page.end ? firstInboxUids(
        (await client.command(`UID SEARCH UID ${page.first}:${page.end - 1}${page.filter}`)).lines, page.first, page.end,
      ) : [];
      const messages: InboxChanges["messages"] = [];
      let uncertainStart = false;
      for (const uid of uids.slice(0, 20)) {
        const fetched = await client.command(`UID FETCH ${uid} (UID INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])`);
        const header = fetched.literals[0];
        if (!header) continue; // Expunged after SEARCH.
        const attrs = fetched.lines.join(" ");
        if (!new RegExp(`\\bUID ${uid}\\b`, "iu").test(attrs)) throw new Error("IMAP 返回了不同的邮件。");
        const at = Date.parse(/\bINTERNALDATE "([\d A-Za-z:+-]+)"/iu.exec(attrs)?.[1] ?? "");
        if (since !== undefined) {
          if (!Number.isFinite(at)) throw new Error("IMAP 没有返回有效的收信时间。");
          if (at < since) {
            if (since - at < 1000) uncertainStart = true;
            continue;
          }
        }
        const { from, subject } = parseMimeMessage(header.toString("utf8") + "\r\n\r\n");
        messages.push({ id: `${validity}:${uid}`, from, subject, ...(Number.isFinite(at) && { at }) });
      }
      const resume = uids.length > 20 ? uids[19]! + 1 : page.end;
      const prefix = since !== undefined && resume < end ? `${validity}:${end}:${since}` : validity;
      return { cursor: `${prefix}:${resume}`, messages, more: resume < next, ...(uncertainStart && { uncertainStart: true }) };
    }, signal);
  }

  async #fetchSummaries(client: ImapClient, uids: number[]): Promise<MailSummary[]> {
    if (!uids.length) return [];
    const out: MailSummary[] = [];
    // Fetch headers + flags with BODY.PEEK so unread flags are never mutated.
    for (const uid of uids) {
      const res = await client.command(`UID FETCH ${uid} (FLAGS BODY.PEEK[HEADER.FIELDS (FROM TO SUBJECT DATE MESSAGE-ID)])`);
      const flagsLine = res.lines.find(l => l.includes("FLAGS")) ?? "";
      const unread = !flagsLine.includes("\\Seen");
      const rawHeader = res.literals[0]?.toString("latin1") ?? "";
      const parsed = parseMimeMessage(rawHeader + "\r\n\r\n");
      const ts = Date.parse(parsed.date) || 0;
      out.push({
        account: this.account.alias,
        id: String(uid),
        from: parsed.from,
        to: parsed.to,
        subject: parsed.subject,
        date: parsed.date || (ts ? new Date(ts).toISOString() : ""),
        timestamp: ts,
        snippet: "",
        unread,
        hasAttachments: false,
      });
    }
    return out.sort((a, b) => b.timestamp - a.timestamp);
  }

  async list(limit: number, unreadOnly: boolean): Promise<MailSummary[]> {
    const capped = Math.max(1, Math.min(limit, 50));
    return this.#withImap(async client => {
      await client.command("SELECT INBOX");
      const res = await client.command(unreadOnly ? "UID SEARCH UNSEEN" : "UID SEARCH ALL");
      const uids = parseSearchUids(res.lines).slice(-capped).reverse();
      return this.#fetchSummaries(client, uids);
    });
  }

  async search(query: string, limit: number): Promise<MailSummary[]> {
    const capped = Math.max(1, Math.min(limit, 50));
    const q = query.trim();
    if (!q) return this.list(capped, false);
    const isAscii = /^[\x20-\x7E]+$/u.test(q);
    return this.#withImap(async client => {
      await client.command("SELECT INBOX");
      if (isAscii) {
        try {
          const res = await client.command(`UID SEARCH TEXT ${imapQuote(q)}`);
          const uids = parseSearchUids(res.lines).slice(-capped).reverse();
          return await this.#fetchSummaries(client, uids);
        } catch {}
      }
      // Fallback for non-ASCII / Chinese queries on servers without UTF-8 SEARCH (e.g. QQ Mail):
      // inspect the newest 100 headers in UTF-8 locally.
      const all = await client.command("UID SEARCH ALL");
      const recent = parseSearchUids(all.lines).slice(-100).reverse();
      const summaries = await this.#fetchSummaries(client, recent);
      const needle = q.toLowerCase();
      return summaries.filter(s =>
        s.subject.toLowerCase().includes(needle) || s.from.toLowerCase().includes(needle) || s.to.toLowerCase().includes(needle),
      ).slice(0, capped);
    });
  }

  async read(id: string, maxChars = 12_000): Promise<MailDetail> {
    const uid = Number(id);
    if (!Number.isSafeInteger(uid) || uid <= 0) throw new Error(`invalid IMAP message id: ${id}`);
    return this.#withImap(async client => {
      await client.command("SELECT INBOX");
      const res = await client.command(`UID FETCH ${uid} (FLAGS BODY.PEEK[])`);
      const flagsLine = res.lines.find(l => l.includes("FLAGS")) ?? "";
      const unread = !flagsLine.includes("\\Seen");
      const raw = res.literals[0]?.toString("latin1");
      if (!raw) throw new Error(`IMAP message ${uid} not found`);
      const parsed = parseMimeMessage(raw);
      const ts = Date.parse(parsed.date) || 0;
      const date = parsed.date || (ts ? new Date(ts).toISOString() : "");
      const wrapped = wrapUntrustedEmail(
        { account: this.account.alias, id: String(uid), from: parsed.from, to: parsed.to, subject: parsed.subject, date },
        parsed.text,
        maxChars,
      );
      return {
        account: this.account.alias,
        id: String(uid),
        from: parsed.from,
        to: parsed.to,
        cc: parsed.cc,
        replyTo: parsed.replyTo,
        subject: parsed.subject,
        date,
        timestamp: ts,
        messageId: parsed.messageId,
        references: parsed.references || undefined,
        snippet: parsed.text.slice(0, 160),
        unread,
        hasAttachments: parsed.attachments.length > 0,
        body: wrapped.body,
        truncated: wrapped.truncated,
        totalChars: wrapped.totalChars,
        attachments: parsed.attachments,
      };
    });
  }

  async createDraft(opts: { to?: string; cc?: string; subject?: string; body: string; replyToId?: string }): Promise<MailDraftResult> {
    let to = opts.to?.trim() ?? "";
    const cc = opts.cc?.trim() ?? "";
    let subject = opts.subject?.trim() ?? "";
    let inReplyTo: string | undefined;
    let references: string | undefined;

    if (opts.replyToId) {
      const orig = await this.read(opts.replyToId, 2_000);
      if (!to) to = orig.replyTo || orig.from;
      if (!subject) subject = /^re:/iu.test(orig.subject) ? orig.subject : `Re: ${orig.subject}`;
      inReplyTo = orig.messageId || undefined;
      references = [orig.references, inReplyTo].filter(Boolean).join(" ") || undefined;
    }

    if (!to) throw new Error("draft requires recipient --to (or --reply-to <messageId>)");
    if (!subject) throw new Error("draft requires --subject");

    const draftId = `d_${randomBytes(6).toString("hex")}`;
    const draft = normalizeDraft({
      draftId,
      account: this.account.alias,
      from: this.account.email,
      to,
      cc,
      subject,
      body: opts.body,
      inReplyTo,
      references,
    });
    await writeAtomicJson(this.#draftFile(draftId), { ...draft, createdAt: Date.now() });

    // Best-effort copy into IMAP Drafts folder so the user can also inspect it in their mail client.
    const raw = buildRfc2822Message(draft);
    await this.#withImap(async client => {
      for (const box of ["Drafts", "&g0l6P3ux-"]) {
        try { await client.append(box, raw); return; } catch {}
      }
    }).catch(() => {});

    return draft;
  }

  #draftFile(draftId: string): string {
    if (!/^d_[0-9a-f]{12}$/u.test(draftId)) throw new MailRejected("找不到这个本地草稿编号，请重新起草。");
    return join(this.#draftsDir, `${this.account.alias}-${draftId}.json`);
  }

  async getDraft(draftId: string, signal?: AbortSignal): Promise<MailDraftResult> {
    let saved: MailDraftResult;
    try {
      saved = JSON.parse(await readFile(this.#draftFile(draftId), { encoding: "utf8", signal }));
    } catch { throw new Error("无法从本地记录读回这封草稿，请重新起草。"); }
    if (!saved || saved.draftId !== draftId || saved.account !== this.account.alias || saved.from !== this.account.email ||
        Object.keys(saved).some(k => !["draftId", "account", "from", "to", "cc", "subject", "body", "inReplyTo", "references", "createdAt"].includes(k))) {
      throw new Error("无法从这封旧草稿完整还原待发送的内容，请重新起草。");
    }
    return normalizeDraft(saved);
  }

  async updateDraft(draftId: string, opts: { to?: string; cc?: string; subject?: string; body: string }, signal?: AbortSignal): Promise<MailDraftResult> {
    const existing = await this.getDraft(draftId, signal);
    const updated = normalizeDraft({
      ...existing,
      to: opts.to?.trim() || existing.to,
      cc: opts.cc?.trim() ?? existing.cc,
      subject: opts.subject?.trim() || existing.subject,
      body: opts.body,
    });
    await writeAtomicJson(this.#draftFile(draftId), updated);
    return updated;
  }

  async sendDraft(approved: MailDraftResult, signal?: AbortSignal): Promise<{ account: string; draftId: string }> {
    const draft = normalizeDraft(approved);
    const file = this.#draftFile(draft.draftId);
    if (draft.account !== this.account.alias || draft.from !== this.account.email) throw new MailRejected("发件人与当前邮箱不符，邮件尚未提交。");
    const password = await this.#password().catch(() => { throw new MailRejected("无法取得 SMTP 邮箱授权，邮件尚未提交。"); });
    const recipients = [...new Set([draft.to, draft.cc].filter(Boolean).flatMap(list => list.split(", ")))];
    await sendViaSmtp({
      host: this.account.smtpHost,
      port: this.account.smtpPort ?? 465,
      useTls: this.account.tls ?? true,
      username: this.account.username ?? this.account.email,
      password,
      from: draft.from,
      recipients,
      rawMessage: buildRfc2822Message(draft),
      signal,
    });
    await unlink(file).catch(() => {});
    return { account: this.account.alias, draftId: draft.draftId };
  }
}
