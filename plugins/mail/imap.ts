import { randomBytes } from "node:crypto";
import { chmod, mkdir, readFile, rename, unlink, writeFile } from "node:fs/promises";
import { connect as tcpConnect } from "node:net";
import type { Socket } from "node:net";
import { dirname, join } from "node:path";
import { connect as tlsConnect } from "node:tls";
import {
  buildRfc2822Message,
  extractEmailAddress,
  parseMimeMessage,
  wrapUntrustedEmail,
} from "./sanitize.ts";
import type { MailDetail, MailDraftResult, MailSummary } from "./gmail.ts";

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

type StoredLocalDraft = {
  draftId: string;
  account: string;
  from: string;
  to: string;
  cc: string;
  subject: string;
  body: string;
  inReplyTo?: string;
  references?: string;
  createdAt: number;
};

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

  static async connect(host: string, port: number, useTls: boolean, timeoutMs = 20_000): Promise<ImapClient> {
    if (!useTls && host !== "127.0.0.1" && host !== "localhost") {
      throw new Error("Plaintext IMAP is only permitted on localhost");
    }
    const socket = await new Promise<Socket>((resolve, reject) => {
      const timer = setTimeout(() => { s.destroy(); reject(new Error(`IMAP connect timeout (${host}:${port})`)); }, timeoutMs);
      const s = useTls
        ? tlsConnect({ host, port, servername: host }, () => { clearTimeout(timer); resolve(s); })
        : tcpConnect({ host, port }, () => { clearTimeout(timer); resolve(s); });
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
}): Promise<void> {
  if (!opts.useTls && opts.host !== "127.0.0.1" && opts.host !== "localhost") {
    throw new Error("Plaintext SMTP is only permitted on localhost");
  }
  const socket = await new Promise<Socket>((resolve, reject) => {
    const timer = setTimeout(() => { s.destroy(); reject(new Error(`SMTP connect timeout (${opts.host}:${opts.port})`)); }, 20_000);
    const s = opts.useTls
      ? tlsConnect({ host: opts.host, port: opts.port, servername: opts.host }, () => { clearTimeout(timer); resolve(s); })
      : tcpConnect({ host: opts.host, port: opts.port }, () => { clearTimeout(timer); resolve(s); });
    s.once("error", err => { clearTimeout(timer); reject(err); });
  });

  let buf = "";
  let waiters: (() => void)[] = [];
  let closed = false;
  let sockErr: Error | undefined;
  socket.setEncoding("utf8");
  socket.on("data", chunk => { buf += chunk; const w = waiters; waiters = []; for (const f of w) f(); });
  socket.on("error", err => { sockErr = err; closed = true; const w = waiters; waiters = []; for (const f of w) f(); });
  socket.on("close", () => { closed = true; const w = waiters; waiters = []; for (const f of w) f(); });

  async function readReply(): Promise<{ code: number; text: string }> {
    const lines: string[] = [];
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
      lines.push(line);
      if (/^\d{3} /u.test(line)) {
        return { code: Number(line.slice(0, 3)), text: lines.join("\n") };
      }
    }
  }

  async function cmd(line: string, expect: number[]): Promise<void> {
    socket.write(line + "\r\n");
    const r = await readReply();
    if (!expect.includes(r.code)) throw new Error(`SMTP error (${r.code}): ${r.text}`);
  }

  try {
    const greet = await readReply();
    if (greet.code !== 220) throw new Error(`Unexpected SMTP greeting (${greet.code}): ${greet.text}`);
    await cmd("EHLO dou.local", [250]);
    await cmd("AUTH LOGIN", [334]);
    await cmd(Buffer.from(opts.username, "utf8").toString("base64"), [334]);
    await cmd(Buffer.from(opts.password, "utf8").toString("base64"), [235]);
    await cmd(`MAIL FROM:<${extractEmailAddress(opts.from)}>`, [250]);
    for (const rcpt of opts.recipients) {
      await cmd(`RCPT TO:<${extractEmailAddress(rcpt)}>`, [250, 251]);
    }
    await cmd("DATA", [354]);
    // RFC 5321 dot-stuffing.
    const stuffed = opts.rawMessage.replace(/\r?\n/gu, "\r\n").replace(/^\./gmu, "..");
    socket.write(stuffed + "\r\n.\r\n");
    const dataRes = await readReply();
    if (dataRes.code !== 250) throw new Error(`SMTP DATA rejected (${dataRes.code}): ${dataRes.text}`);
    await cmd("QUIT", [221]).catch(() => {});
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

  async #withImap<T>(fn: (client: ImapClient) => Promise<T>): Promise<T> {
    const password = await this.#password();
    const client = await ImapClient.connect(
      this.account.host,
      this.account.port ?? 993,
      this.account.tls ?? true,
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
      if (!to) to = extractEmailAddress(orig.replyTo || orig.from);
      if (!subject) subject = /^re:/iu.test(orig.subject) ? orig.subject : `Re: ${orig.subject}`;
      inReplyTo = orig.messageId || undefined;
      references = orig.messageId || undefined;
    }

    if (!to) throw new Error("draft requires recipient --to (or --reply-to <messageId>)");
    if (!subject) throw new Error("draft requires --subject");

    const draftId = `d_${randomBytes(6).toString("hex")}`;
    const stored: StoredLocalDraft = {
      draftId,
      account: this.account.alias,
      from: this.account.email,
      to,
      cc,
      subject,
      body: opts.body,
      inReplyTo,
      references,
      createdAt: Date.now(),
    };
    await writeAtomicJson(join(this.#draftsDir, `${this.account.alias}-${draftId}.json`), stored);

    // Best-effort copy into IMAP Drafts folder so the user can also inspect it in their mail client.
    const raw = buildRfc2822Message({ from: stored.from, to, cc, subject, body: opts.body, inReplyTo, references });
    await this.#withImap(async client => {
      for (const box of ["Drafts", "&g0l6P3ux-"]) {
        try { await client.append(box, raw); return; } catch {}
      }
    }).catch(() => {});

    return { account: this.account.alias, draftId, from: stored.from, to, cc, subject, body: opts.body };
  }

  async updateDraft(draftId: string, opts: { to?: string; cc?: string; subject?: string; body: string }): Promise<MailDraftResult> {
    const file = join(this.#draftsDir, `${this.account.alias}-${draftId}.json`);
    let existing: StoredLocalDraft;
    try {
      existing = JSON.parse(await readFile(file, "utf8")) as StoredLocalDraft;
    } catch {
      throw new Error(`draft not found: ${draftId}`);
    }
    const updated: StoredLocalDraft = {
      ...existing,
      to: opts.to?.trim() || existing.to,
      cc: opts.cc?.trim() ?? existing.cc,
      subject: opts.subject?.trim() || existing.subject,
      body: opts.body,
    };
    await writeAtomicJson(file, updated);
    return {
      account: this.account.alias,
      draftId,
      from: updated.from,
      to: updated.to,
      cc: updated.cc,
      subject: updated.subject,
      body: updated.body,
    };
  }

  async sendDraft(draftId: string): Promise<{ account: string; draftId: string; messageId: string }> {
    const file = join(this.#draftsDir, `${this.account.alias}-${draftId}.json`);
    let draft: StoredLocalDraft;
    try {
      draft = JSON.parse(await readFile(file, "utf8")) as StoredLocalDraft;
    } catch {
      throw new Error(`draft not found: ${draftId}`);
    }
    const password = await this.#password();
    const rawMessage = buildRfc2822Message({
      from: draft.from,
      to: draft.to,
      cc: draft.cc,
      subject: draft.subject,
      body: draft.body,
      inReplyTo: draft.inReplyTo,
      references: draft.references,
    });
    const recipients = [draft.to, ...(draft.cc ? draft.cc.split(",") : [])].map(s => s.trim()).filter(Boolean);
    await sendViaSmtp({
      host: this.account.smtpHost,
      port: this.account.smtpPort ?? 465,
      useTls: this.account.tls ?? true,
      username: this.account.username ?? this.account.email,
      password,
      from: draft.from,
      recipients,
      rawMessage,
    });
    await unlink(file).catch(() => {});
    return { account: this.account.alias, draftId, messageId: `smtp:${draftId}` };
  }
}
