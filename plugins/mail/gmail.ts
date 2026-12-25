import { createHash, randomBytes } from "node:crypto";
import { once } from "node:events";
import { chmod, mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { createServer, type ServerResponse } from "node:http";
import { dirname, join } from "node:path";
import {
  decodeHtmlEntities,
  buildRfc2822Message,
  decodeHeader,
  htmlToSafeText,
  normalizeDraft,
  NotSent,
  sanitizePlainText,
  wrapUntrustedEmail,
} from "./sanitize.ts";
import type { ParsedAttachment } from "./sanitize.ts";

// Reading, drafting, sending and changing labels (marking read) in one scope; it cannot delete permanently.
export const GMAIL_SCOPES = ["https://www.googleapis.com/auth/gmail.modify"];

export type MailSummary = {
  account: string;
  id: string;
  threadId?: string;
  from: string;
  to: string;
  subject: string;
  date: string;
  timestamp: number;
  snippet: string;
  unread: boolean;
  hasAttachments: boolean;
  /** An unsent draft in the thread, which Gmail lists among the messages; without it a model takes it for a sent reply. */
  draft?: true;
};

// What arrived in the inbox after `cursor`. `reset` says the provider could not tell, so the cursor starts over from now.
export type InboxChanges = {
  cursor: string;
  messages: { id: string; from: string; subject: string }[];
  reset?: true;
};

class GmailApiError extends Error {
  readonly status: number;
  constructor(status: number, message: string) { super(message); this.status = status; }
}

export type MailDetail = MailSummary & {
  cc: string;
  replyTo: string;
  messageId: string;
  references?: string;
  /** What of the mail's words `body` lacks, for the model to say instead of taking `body` for the whole mail. */
  missing?: string;
  body: string;
  truncated: boolean;
  totalChars: number;
  attachments: ParsedAttachment[];
};

export type MailDraftResult = {
  account: string;
  draftId: string;
  threadId?: string;
  from: string;
  to: string;
  cc: string;
  subject: string;
  body: string;
  inReplyTo?: string;
  references?: string;
};

export type GmailAccountConfig = {
  alias: string;
  email: string;
  provider: "gmail";
  apiBase?: string;
  tokenUrl?: string;
};

export type GmailOAuthClient = {
  clientId: string;
  clientSecret: string;
  authUrl?: string;
  tokenUrl?: string;
};

type StoredToken = {
  email?: string;
  access_token: string;
  refresh_token?: string;
  expires_at: number;
  scope?: string;
};

function base64Url(input: Buffer | string): string {
  return Buffer.from(input).toString("base64").replace(/\+/gu, "-").replace(/\//gu, "_").replace(/=+$/u, "");
}

function decodeBase64Url(input: string): string {
  const padded = input.replace(/-/gu, "+").replace(/_/gu, "/");
  return Buffer.from(padded, "base64").toString("utf8");
}

export async function writeAtomicJson(file: string, data: unknown): Promise<void> {
  await mkdir(dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  await writeFile(tmp, JSON.stringify(data, null, 2) + "\n", { mode: 0o600 });
  await chmod(tmp, 0o600).catch(() => {});
  await rename(tmp, file);
}

// A token belongs to the address that authorized it, so an alias given to another address cannot use it.
async function readGmailToken(file: string, email: string): Promise<StoredToken> {
  const token = JSON.parse(await readFile(file, "utf8")) as StoredToken;
  if (token.email !== undefined && token.email.toLowerCase() !== email.toLowerCase()) throw new Error("Gmail 账号需要重新授权。");
  return token;
}

type GmailPart = {
  mimeType?: string;
  filename?: string;
  headers?: { name?: string; value?: string }[];
  body?: { size?: number; data?: string; attachmentId?: string };
  parts?: GmailPart[];
};

type GmailMessage = {
  id: string;
  threadId?: string;
  labelIds?: string[];
  snippet?: string;
  internalDate?: string;
  payload?: GmailPart;
};

function headerOf(msg: GmailMessage, name: string): string {
  const lower = name.toLowerCase();
  const h = msg.payload?.headers?.find(item => item.name?.toLowerCase() === lower);
  return h?.value ? decodeHeader(h.value) : "";
}

// Gmail writes a snippet's quotes and ampersands as HTML does.
const snippetOf = (msg: GmailMessage) => sanitizePlainText(decodeHtmlEntities(msg.snippet ?? ""));

function extractGmailParts(root?: GmailPart): { text: string; hidden: number; missing: string[]; attachments: ParsedAttachment[] } {
  const attachments: ParsedAttachment[] = [];
  let left = 0;
  type Body = { text: string; page?: { hidden: number } };

  function read(part: GmailPart): Body[] {
    const mime = (part.mimeType ?? "").toLowerCase();
    if (!part.filename && part.body?.attachmentId && /^text\/(?:plain|html)$/u.test(mime)) left++;
    else if (part.filename || part.body?.attachmentId) {
      attachments.push({
        filename: decodeHeader(part.filename || "attachment"),
        mimeType: mime || "application/octet-stream",
        size: part.body?.size ?? 0,
      });
    } else if (mime === "text/plain" && part.body?.data) {
      return [{ text: sanitizePlainText(decodeBase64Url(part.body.data)) }];
    } else if (mime === "text/html" && part.body?.data) {
      const { text, hidden } = htmlToSafeText(decodeBase64Url(part.body.data));
      return [{ text, page: { hidden } }];
    }
    const bodies = (part.parts ?? []).flatMap(read);
    if (mime !== "multipart/alternative") return bodies;
    // The same mail written twice. Some senders' plain version lacks links their page has.
    const plain = bodies.filter(({ text, page }) => text && !page), pages = bodies.filter(({ page }) => page);
    const words = plain.map(({ text }) => text).join("\n");
    const usePage = !words || pages.some(({ text }) => (text.match(/(?:https?:\/\/|mailto:)[^\s<>]+/gu) ?? []).some(url => !words.includes(url.replace(/^mailto:/u, ""))));
    return usePage ? pages : plain;
  }

  const bodies = root ? read(root) : [];
  const hidden = bodies.reduce((sum, { page }) => sum + (page?.hidden ?? 0), 0);
  return {
    text: bodies.map(({ text }) => text).filter(Boolean).join("\n\n"),
    hidden,
    missing: [
      ...left ? [`正文有 ${left} 部分太大，没有取回来`] : [],
      ...hidden ? [`有 ${hidden} 个字在邮件里被设成看不见，没有列出`] : [],
    ],
    attachments,
  };
}

export class GmailDriver {
  readonly account: GmailAccountConfig;
  readonly #client: GmailOAuthClient;
  readonly #tokenFile: string;
  readonly #apiBase: string;
  readonly #tokenUrl: string;
  #refreshing: Promise<string> | undefined;

  constructor(account: GmailAccountConfig, client: GmailOAuthClient, dataDir: string) {
    this.account = account;
    this.#client = client;
    this.#tokenFile = join(dataDir, "tokens", `${account.alias}.json`);
    this.#apiBase = (account.apiBase ?? "https://gmail.googleapis.com/gmail/v1/users/me").replace(/\/+$/u, "");
    this.#tokenUrl = account.tokenUrl ?? client.tokenUrl ?? "https://oauth2.googleapis.com/token";
  }

  async hasToken(): Promise<boolean> {
    try {
      const tok = await readGmailToken(this.#tokenFile, this.account.email);
      return Boolean(tok.access_token || tok.refresh_token);
    } catch {
      return false;
    }
  }

  async #accessToken(signal?: AbortSignal): Promise<string> {
    let stored: StoredToken;
    try {
      stored = await readGmailToken(this.#tokenFile, this.account.email);
    } catch {
      throw new Error(`Gmail account "${this.account.alias}" is not authorized yet. Run: dou-plugin mail add-gmail --alias ${this.account.alias}`);
    }
    if (stored.access_token && stored.expires_at > Date.now() + 60_000) {
      return stored.access_token;
    }
    if (!stored.refresh_token) {
      throw new Error(`Gmail token for "${this.account.alias}" expired and has no refresh_token; re-authorize.`);
    }
    if (!this.#refreshing) {
      this.#refreshing = (async () => {
        if (!this.#client.clientId || !this.#client.clientSecret) {
          throw new Error("Gmail OAuth clientId/clientSecret not configured in mail plugin");
        }
        const body = new URLSearchParams({
          client_id: this.#client.clientId,
          client_secret: this.#client.clientSecret,
          refresh_token: stored.refresh_token!,
          grant_type: "refresh_token",
        });
        const res = await fetch(this.#tokenUrl, {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body,
          signal,
        });
        const data = await res.json().catch(() => ({})) as { access_token?: string; expires_in?: number };
        if (!res.ok || !data.access_token) {
          throw new Error(`Gmail token refresh failed for "${this.account.alias}" (HTTP ${res.status})`);
        }
        const updated: StoredToken = {
          email: this.account.email,
          access_token: data.access_token,
          refresh_token: stored.refresh_token,
          expires_at: Date.now() + (data.expires_in ?? 3600) * 1000,
          scope: stored.scope,
        };
        await writeAtomicJson(this.#tokenFile, updated);
        return updated.access_token;
      })().finally(() => { this.#refreshing = undefined; });
    }
    return this.#refreshing;
  }

  async #api<T>(method: string, path: string, body?: unknown, signal?: AbortSignal): Promise<T> {
    const token = await this.#accessToken(signal);
    const res = await fetch(`${this.#apiBase}${path}`, {
      method,
      redirect: method === "GET" ? "follow" : "error",
      headers: {
        Authorization: `Bearer ${token}`,
        ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
      },
      ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
      signal,
    });
    if (!res.ok) {
      const text = await res.text().catch(() => "");
      throw new GmailApiError(res.status, `Gmail API ${method} ${path} failed (${res.status}): ${text.slice(0, 240)}`);
    }
    return await res.json() as T;
  }

  async profile(signal?: AbortSignal): Promise<{ emailAddress: string; historyId?: string }> {
    return this.#api("GET", "/profile", undefined, signal);
  }

  async inboxCursor(signal?: AbortSignal): Promise<string> {
    const profile = await this.profile(signal);
    if (profile.emailAddress.toLowerCase() !== this.account.email.toLowerCase() || !/^\d+$/u.test(profile.historyId ?? "")) {
      throw new Error("Gmail 没有返回这个邮箱的收件进度。");
    }
    return profile.historyId!;
  }

  // Gmail keeps the change history for about a week; past that, or on any history it no longer has, start again from now.
  async inboxChanges(cursor: string, signal?: AbortSignal): Promise<InboxChanges> {
    const ids = new Set<string>();
    let next = cursor, pageToken: string | undefined;
    do {
      const query = new URLSearchParams({ startHistoryId: cursor, historyTypes: "messageAdded", labelId: "INBOX", maxResults: "100" });
      if (pageToken) query.set("pageToken", pageToken);
      let page: { history?: { messagesAdded?: { message: { id: string } }[] }[]; nextPageToken?: string; historyId: string };
      try { page = await this.#api("GET", "/history?" + query, undefined, signal); }
      catch (error) {
        if (error instanceof GmailApiError && error.status === 404) return { cursor: await this.inboxCursor(signal), messages: [], reset: true };
        throw error;
      }
      for (const change of page.history ?? []) for (const added of change.messagesAdded ?? []) ids.add(added.message.id);
      next = page.historyId;
      pageToken = page.nextPageToken;
    } while (pageToken);
    const messages: InboxChanges["messages"] = [];
    for (const id of ids) {
      const path = "/messages/" + encodeURIComponent(id) + "?format=metadata&metadataHeaders=From&metadataHeaders=Subject&fields=id,labelIds,payload/headers";
      let mail: GmailMessage;
      try { mail = await this.#api("GET", path, undefined, signal); }
      catch (error) { if (error instanceof GmailApiError && error.status === 404) continue; throw error; }
      if (mail.labelIds?.includes("INBOX") && !mail.labelIds.includes("DRAFT")) {
        messages.push({ id, from: headerOf(mail, "From"), subject: headerOf(mail, "Subject") });
      }
    }
    return { cursor: next, messages };
  }

  async #listByQuery(q: string | undefined, limit: number, signal?: AbortSignal): Promise<MailSummary[]> {
    const params = new URLSearchParams({ maxResults: String(Math.max(1, Math.min(limit, 50))) });
    if (q) params.set("q", q);
    const listed = await this.#api<{ messages?: { id: string; threadId?: string }[] }>("GET", `/messages?${params}`, undefined, signal);
    const ids = listed.messages ?? [];
    if (!ids.length) return [];
    const details = await Promise.all(ids.map(m =>
      this.#api<GmailMessage>("GET", `/messages/${encodeURIComponent(m.id)}?format=metadata&metadataHeaders=From&metadataHeaders=To&metadataHeaders=Subject&metadataHeaders=Date`, undefined, signal),
    ));
    return details.map(msg => {
      const ts = Number(msg.internalDate) || Date.parse(headerOf(msg, "Date")) || 0;
      return {
        account: this.account.alias,
        id: msg.id,
        threadId: msg.threadId,
        from: headerOf(msg, "From"),
        to: headerOf(msg, "To"),
        subject: headerOf(msg, "Subject"),
        date: headerOf(msg, "Date") || (ts ? new Date(ts).toISOString() : ""),
        timestamp: ts,
        snippet: snippetOf(msg),
        unread: Boolean(msg.labelIds?.includes("UNREAD")),
        hasAttachments: false,
        ...(msg.labelIds?.includes("DRAFT") ? { draft: true as const } : {}),
      };
    });
  }

  async list(limit: number, unreadOnly: boolean, signal?: AbortSignal): Promise<MailSummary[]> {
    return this.#listByQuery(unreadOnly ? "is:unread" : undefined, limit, signal);
  }

  async search(query: string, limit: number, signal?: AbortSignal): Promise<MailSummary[]> {
    return this.#listByQuery(query, limit, signal);
  }

  async read(id: string, maxChars = 12_000, signal?: AbortSignal): Promise<MailDetail> {
    const msg = await this.#api<GmailMessage>("GET", `/messages/${encodeURIComponent(id)}?format=full`, undefined, signal);
    const { text, hidden, missing, attachments } = extractGmailParts(msg.payload);
    // Gmail's snippet would bring the hidden words back.
    const instead = text || hidden ? "" : snippetOf(msg);
    if (!text) missing.unshift(instead ? "没有读到正文，下面只是 Gmail 给的开头摘要，不是全文" : "没有读到看得见的正文");
    const from = headerOf(msg, "From");
    const to = headerOf(msg, "To");
    const cc = headerOf(msg, "Cc");
    const replyTo = headerOf(msg, "Reply-To");
    const subject = headerOf(msg, "Subject");
    const ts = Number(msg.internalDate) || Date.parse(headerOf(msg, "Date")) || 0;
    const date = headerOf(msg, "Date") || (ts ? new Date(ts).toISOString() : "");
    const messageId = headerOf(msg, "Message-ID");
    const wrapped = wrapUntrustedEmail({ account: this.account.alias, id: msg.id, from, to, subject, date }, text || instead, maxChars);
    return {
      account: this.account.alias,
      id: msg.id,
      threadId: msg.threadId,
      from,
      to,
      cc,
      replyTo,
      subject,
      date,
      timestamp: ts,
      messageId,
      references: headerOf(msg, "References") || undefined,
      snippet: text ? snippetOf(msg) : instead,
      unread: Boolean(msg.labelIds?.includes("UNREAD")),
      hasAttachments: attachments.length > 0,
      ...(msg.labelIds?.includes("DRAFT") ? { draft: true as const } : {}),
      ...(missing.length ? { missing: missing.join("；") } : {}),
      body: wrapped.body,
      truncated: wrapped.truncated,
      totalChars: wrapped.totalChars,
      attachments,
    };
  }

  async createDraft(opts: { to?: string; cc?: string; subject?: string; body: string; replyToId?: string }, signal?: AbortSignal): Promise<MailDraftResult> {
    let to = opts.to?.trim() ?? "";
    const cc = opts.cc?.trim() ?? "";
    let subject = opts.subject?.trim() ?? "";
    let threadId: string | undefined;
    let inReplyTo: string | undefined;
    let references: string | undefined;

    if (opts.replyToId) {
      const orig = await this.#api<GmailMessage>(
        "GET",
        `/messages/${encodeURIComponent(opts.replyToId)}?format=metadata&metadataHeaders=From&metadataHeaders=Reply-To&metadataHeaders=Subject&metadataHeaders=Message-ID&metadataHeaders=References`,
        undefined,
        signal,
      );
      threadId = orig.threadId;
      const origFrom = headerOf(orig, "Reply-To") || headerOf(orig, "From");
      if (!to) to = origFrom;
      const origSub = headerOf(orig, "Subject");
      if (!subject) subject = /^re:/iu.test(origSub) ? origSub : `Re: ${origSub}`;
      inReplyTo = headerOf(orig, "Message-ID") || undefined;
      const prevRefs = headerOf(orig, "References");
      references = [prevRefs, inReplyTo].filter(Boolean).join(" ") || undefined;
    }

    if (!to) throw new Error("draft requires recipient --to (or --reply-to <messageId>)");
    if (!subject) throw new Error("draft requires --subject");

    const draft = normalizeDraft({ from: this.account.email, to, cc, subject, body: opts.body, inReplyTo, references });
    const created = await this.#api<{ id: string; message?: { threadId?: string } }>("POST", "/drafts", {
      message: { raw: base64Url(buildRfc2822Message(draft)), threadId },
    }, signal);
    if (!created.id) throw new Error("Gmail returned no draft ID");
    return { ...draft, account: this.account.alias, draftId: created.id, threadId: created.message?.threadId ?? threadId };
  }

  // Dou's own record of the draft is what Max approves; Gmail's copy only mirrors it.
  async markRead(ids: string[], signal?: AbortSignal) {
    try {
      for (const id of ids) await this.#api("POST", `/messages/${encodeURIComponent(id)}/modify`, { removeLabelIds: ["UNREAD"] }, signal);
    } catch (error) {
      // An account connected before 2026-12-02 holds a read-only grant.
      if (error instanceof GmailApiError && error.status === 403) {
        throw new Error(`${this.account.email} 的授权还不能修改邮件。请在主 Mac 的 Dou 里重新连接这个 Gmail 账号。`);
      }
      throw error;
    }
  }

  async updateDraft(draft: MailDraftResult, signal?: AbortSignal) {
    await this.#api("PUT", `/drafts/${encodeURIComponent(draft.draftId)}`, {
      id: draft.draftId,
      message: { raw: base64Url(buildRfc2822Message(draft)), threadId: draft.threadId },
    }, signal);
  }

  async sendDraft(draft: MailDraftResult, signal?: AbortSignal) {
    if (draft.from !== this.account.email) throw new NotSent("发件人与当前邮箱不符");
    // A token refresh that fails happens before the send request; the request then finds the refreshed token stored.
    await this.#accessToken(signal).catch(error => { throw new NotSent(error.message); });
    const deadline = AbortSignal.timeout(60_000);
    // The message in the request replaces the stored draft before it is sent, so Gmail sends the approved content
    // ("you can provide updates in the send request", developers.google.com/workspace/gmail/api/guides/drafts).
    const sent = await this.#api<{ id?: string }>("POST", "/drafts/send", {
      id: draft.draftId,
      message: { raw: base64Url(buildRfc2822Message(normalizeDraft(draft))), threadId: draft.threadId },
    }, signal ? AbortSignal.any([signal, deadline]) : deadline);
    if (!sent.id?.trim()) throw new Error("Gmail 没有返回已发送邮件的编号。");
  }
}

// RFC 8252 ephemeral loopback OAuth2 PKCE (S256) flow for Gmail Desktop clients.
export async function startGmailLoopbackAuth(opts: {
  client: GmailOAuthClient;
  // The account's alias, or how to name it once Google says which address was authorized.
  alias: string | ((email: string) => string);
  dataDir: string;
  // True if this very Gmail address already owned the alias and its saved refresh token.
  saveAccount?: (account: { email: string; alias: string }) => Promise<boolean>;
  loginHint?: string;
  timeoutMs?: number;
}): Promise<{ authUrl: string; waitForResult: () => Promise<{ email: string; alias: string }>; close: () => void }> {
  if (!opts.client.clientId || !opts.client.clientSecret) {
    throw new Error("请先在运行 Dou 的主 Mac 上导入 Google 的桌面应用客户端文件，再连接 Gmail 账号。");
  }
  const verifier = base64Url(randomBytes(32));
  const challenge = base64Url(createHash("sha256").update(verifier).digest());
  const state = base64Url(randomBytes(16));
  const tokenUrl = opts.client.tokenUrl ?? "https://oauth2.googleapis.com/token";
  const authEndpoint = opts.client.authUrl ?? "https://accounts.google.com/o/oauth2/v2/auth";

  let resolveDone!: (value: { email: string; alias: string }) => void;
  let rejectDone!: (error: unknown) => void;
  const done = new Promise<{ email: string; alias: string }>((resolve, reject) => {
    resolveDone = resolve;
    rejectDone = reject;
  });

  const lifetime = new AbortController();
  let processing = false;
  const page = (res: ServerResponse, status: number, text: string) => {
    res.writeHead(status, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
    const escaped = text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
    res.end(`<!doctype html><meta charset="utf-8"><title>Dou</title><p style="font: 17px -apple-system, sans-serif; margin: 4em auto; max-width: 30em">${escaped}</p>`);
  };
  const failed = "授权没成功，回到 Dou 再试一次。";
  const server = createServer((req, res) => {
    const url = new URL(req.url ?? "/", "http://127.0.0.1");
    if (url.pathname !== "/callback") {
      res.writeHead(404);
      res.end("not found");
      return;
    }
    const err = url.searchParams.get("error");
    const code = url.searchParams.get("code");
    const gotState = url.searchParams.get("state");
    if (gotState !== state || processing || (!err && !code)) {
      page(res, 400, "这个授权链接已经失效了，回到 Dou 再试一次。");
      return;
    }
    if (err || !code) {
      page(res, 400, failed);
      rejectDone(new Error("Google 没有完成这次 Gmail 授权。"));
      close();
      return;
    }
    processing = true;
    void (async () => {
      let saving = false;
      try {
        const addr = server.address();
        const port = typeof addr === "object" && addr ? addr.port : 0;
        const redirectUri = `http://127.0.0.1:${port}/callback`;
        const exchange = await fetch(tokenUrl, {
          method: "POST",
          signal: lifetime.signal,
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            client_id: opts.client.clientId,
            client_secret: opts.client.clientSecret,
            code,
            code_verifier: verifier,
            redirect_uri: redirectUri,
            grant_type: "authorization_code",
          }),
        });
        const tok = await exchange.json().catch(() => ({})) as {
          access_token?: string;
          refresh_token?: string;
          expires_in?: number;
          scope?: string;
        };
        if (!exchange.ok || !tok.access_token) {
          throw new Error("Token exchange failed");
        }
        const profileRes = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/profile", {
          signal: lifetime.signal,
          headers: { Authorization: `Bearer ${tok.access_token}` },
        });
        const profile = await profileRes.json().catch(() => ({})) as { emailAddress?: string };
        if (!profileRes.ok || typeof profile.emailAddress !== "string" || !profile.emailAddress) {
          throw new Error(`Failed to fetch Gmail profile (${profileRes.status})`);
        }
        const alias = typeof opts.alias === "string" ? opts.alias : opts.alias(profile.emailAddress);
        const account = { email: profile.emailAddress, alias };
        saving = true;
        lifetime.signal.throwIfAborted();
        const reconnecting = await opts.saveAccount?.(account);
        lifetime.signal.throwIfAborted();
        const tokenFile = join(opts.dataDir, "tokens", `${alias}.json`);
        const previous = reconnecting && !tok.refresh_token
          ? await readGmailToken(tokenFile, account.email).catch(() => undefined) : undefined;
        await writeAtomicJson(tokenFile, {
          email: account.email,
          access_token: tok.access_token,
          refresh_token: tok.refresh_token || previous?.refresh_token,
          expires_at: Date.now() + (tok.expires_in ?? 3600) * 1000,
          scope: tok.scope,
        } satisfies StoredToken);
        page(res, 200, `已把 ${profile.emailAddress} 连到 Dou，可以关掉这个页面了。`);
        resolveDone(account);
        close();
      } catch {
        if (lifetime.signal.aborted) return;
        const message = saving ? "Dou 没能在这台 Mac 上保存 Gmail 账号与授权，请回到 Dou 重试。" : failed;
        console.error(saving ? "Dou could not save the Gmail authorization." : "Google did not complete Gmail authorization.");
        page(res, 500, message);
        rejectDone(new Error(message));
        close();
      }
    })();
  });

  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const addr = server.address();
  const port = typeof addr === "object" && addr ? addr.port : 0;
  const redirectUri = `http://127.0.0.1:${port}/callback`;

  const timer = setTimeout(() => {
    rejectDone(new Error("Gmail OAuth timed out waiting for browser callback"));
    close();
  }, opts.timeoutMs ?? 300_000);
  timer.unref();

  function close() {
    if (lifetime.signal.aborted) return;
    lifetime.abort();
    rejectDone(new Error("这次 Gmail 授权已结束。"));
    clearTimeout(timer);
    server.close();
    server.closeAllConnections();
  }

  const params = new URLSearchParams({
    client_id: opts.client.clientId,
    redirect_uri: redirectUri,
    response_type: "code",
    scope: GMAIL_SCOPES.join(" "),
    access_type: "offline",
    prompt: "consent",
    code_challenge: challenge,
    code_challenge_method: "S256",
    state,
    ...(opts.loginHint ? { login_hint: opts.loginHint } : {}),
  });

  return {
    authUrl: `${authEndpoint}?${params.toString()}`,
    waitForResult: () => done,
    close,
  };
}
