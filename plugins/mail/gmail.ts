import { createHash, randomBytes } from "node:crypto";
import { once } from "node:events";
import { chmod, mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { createServer, type ServerResponse } from "node:http";
import { dirname, join } from "node:path";
import {
  buildRfc2822Message,
  decodeHeader,
  htmlToSafeText,
  MailRejected,
  normalizeDraft,
  sanitizePlainText,
  wrapUntrustedEmail,
} from "./sanitize.ts";
import type { ParsedAttachment } from "./sanitize.ts";
export { MailRejected } from "./sanitize.ts";

export const GMAIL_SCOPES = [
  "https://www.googleapis.com/auth/gmail.readonly",
  "https://www.googleapis.com/auth/gmail.compose",
];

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

export type InboxChanges = {
  cursor: string;
  messages: { id: string; from: string; subject: string; at?: number }[];
  more: boolean;
  reset?: true;
  uncertainStart?: true;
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

async function readGmailToken(file: string, email: string): Promise<StoredToken> {
  const token = JSON.parse(await readFile(file, "utf8")) as StoredToken;
  // Older installations assigned an alias to one address without storing it in the token.
  if (token.email !== undefined && token.email.toLowerCase() !== email.toLowerCase()) throw new Error("Gmail 账号需要重新授权。");
  return token;
}

// Pin an old token before changing who owns this alias. If no account owns an orphaned token, no address may use it.
export async function bindLegacyGmailToken(dataDir: string, alias: string, previousEmail?: string): Promise<void> {
  const file = join(dataDir, "tokens", `${alias}.json`);
  let token: StoredToken;
  try { token = JSON.parse(await readFile(file, "utf8")) as StoredToken; }
  catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return; throw error; }
  if (token.email === undefined) await writeAtomicJson(file, { ...token, email: previousEmail ?? "" });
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

function extractGmailParts(root?: GmailPart): { text: string; attachments: ParsedAttachment[] } {
  const plain: string[] = [];
  const html: string[] = [];
  const attachments: ParsedAttachment[] = [];

  function walk(part?: GmailPart) {
    if (!part) return;
    const mime = (part.mimeType ?? "").toLowerCase();
    if (part.filename || part.body?.attachmentId) {
      attachments.push({
        filename: decodeHeader(part.filename || "attachment"),
        mimeType: mime || "application/octet-stream",
        size: part.body?.size ?? 0,
      });
    } else if (mime === "text/plain" && part.body?.data) {
      plain.push(sanitizePlainText(decodeBase64Url(part.body.data)));
    } else if (mime === "text/html" && part.body?.data) {
      html.push(htmlToSafeText(decodeBase64Url(part.body.data)));
    }
    for (const child of part.parts ?? []) walk(child);
  }

  walk(root);
  return {
    text: plain.filter(Boolean).join("\n\n") || html.filter(Boolean).join("\n\n"),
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
    const sending = method === "POST" && path === "/drafts/send";
    const token = await this.#accessToken(signal).catch(error => {
      if (sending) throw new MailRejected("未能取得邮箱授权，邮件尚未提交给 Gmail。");
      throw error;
    });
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
      if (sending) {
        if ([400, 401, 403, 404, 413, 422, 429].includes(res.status)) {
          throw new MailRejected(`Gmail 拒绝了这次发送请求（HTTP ${res.status}）。`);
        }
        throw new Error(`Gmail 未确认发送结果（HTTP ${res.status}）。`);
      }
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

  // Save the history watermark before listing. Arrivals during the scan are also
  // covered by history, and the channel's transaction deduplicates their IDs.
  async inboxStart(since: number, signal?: AbortSignal): Promise<string> {
    return `since:${since}:${await this.inboxCursor(signal)}`;
  }

  async #inboxHeaders(ids: Iterable<string>, signal?: AbortSignal, since?: number) {
    const messages: InboxChanges["messages"] = [];
    for (const id of ids) {
      const path = "/messages/" + encodeURIComponent(id) + "?format=metadata&metadataHeaders=From&metadataHeaders=Subject&fields=id,labelIds,internalDate,payload/headers";
      let mail: GmailMessage;
      try { mail = await this.#api("GET", path, undefined, signal); }
      catch (error) { if (error instanceof GmailApiError && error.status === 404) continue; throw error; }
      if (mail.id !== id) throw new Error("Gmail 返回了不同的邮件。");
      if (!mail.labelIds?.includes("INBOX") || mail.labelIds.includes("DRAFT")) continue;
      const at = /^\d+$/u.test(mail.internalDate ?? "") ? Number(mail.internalDate) : NaN;
      if (since !== undefined) {
        if (!Number.isSafeInteger(at)) throw new Error("Gmail 没有返回邮件的接收时间。");
        if (at < since) continue;
      }
      messages.push({ id, from: headerOf(mail, "From"), subject: headerOf(mail, "Subject"),
        ...(Number.isSafeInteger(at) ? { at } : {}) });
    }
    return messages;
  }

  async inboxChanges(cursor: string, signal?: AbortSignal): Promise<InboxChanges> {
    if (cursor.startsWith("since:")) {
      const match = /^since:(\d+)(?::(\d+)(?::([^:]+))?)?$/u.exec(cursor);
      if (!match || !Number.isSafeInteger(Number(match[1]))) throw new Error("Gmail 的起始收件时间无法读取。");
      const since = Number(match[1]), history = match[2], token = match[3];
      if (!history) return { cursor: await this.inboxStart(since, signal), messages: [], more: true };
      // Gmail search uses seconds; include the preceding second and check exact
      // provider milliseconds in metadata rather than the sender's Date header.
      const q = "after:" + Math.max(0, Math.floor(since / 1000) - 1);
      const query = new URLSearchParams({ labelIds: "INBOX", q, maxResults: "20", fields: "messages/id,nextPageToken" });
      if (token) query.set("pageToken", decodeURIComponent(token));
      let page: { messages?: { id: string }[]; nextPageToken?: string };
      try { page = await this.#api("GET", "/messages?" + query, undefined, signal); }
      catch (error) {
        if (token && error instanceof GmailApiError && [400, 404].includes(error.status)) {
          return { cursor: await this.inboxStart(since, signal), messages: [], more: true };
        }
        throw error;
      }
      const messages = await this.#inboxHeaders(new Set((page.messages ?? []).map(m => m.id)), signal, since);
      const next = page.nextPageToken ? `since:${since}:${history}:${encodeURIComponent(page.nextPageToken)}` : `handoff:${since}:${history}`;
      if (next === cursor) throw new Error("Gmail 的邮件分页没有继续。");
      return { cursor: next, messages, more: true };
    }
    // Keep the subscription boundary even after a successful history sync. Gmail can
    // expire a healthy watch's history later. Its remaining inbox messages can still
    // be recovered by date and deduplicated by provider ID in the channel transaction.
    const handoff = /^handoff:(\d+):(.+)$/u.exec(cursor);
    // Old numeric cursors carry no subscription date. Preserve their history and
    // save the recovery boundary before a failed or interrupted first request.
    if (!handoff) return { cursor: `handoff:${Date.now()}:${cursor}`, messages: [], more: true };
    const [, since, history] = handoff;
    const page = await this.#historyChanges(history!, signal);
    if (page.reset) return { ...page, cursor: `since:${since}:${page.cursor}`, more: true };
    return { ...page, cursor: `handoff:${since}:${page.cursor}` };
  }

  async #historyChanges(cursor: string, signal?: AbortSignal): Promise<InboxChanges> {
    // Between pages, keep Google's page token and the last fully examined record.
    // If the page token expires, that record is a durable place from which to continue.
    const [start, checkpoint, token] = cursor.split(":");
    if (!start || !/^\d+$/u.test(start) || (checkpoint !== undefined && !/^\d+$/u.test(checkpoint))) {
      throw new Error("Gmail 的收件进度无法读取。");
    }
    const query = new URLSearchParams({ startHistoryId: start, historyTypes: "messageAdded", labelId: "INBOX", maxResults: "20" });
    if (token) query.set("pageToken", decodeURIComponent(token));
    type History = { id: string; messagesAdded?: { message: { id: string } }[] };
    let page: { history?: History[]; nextPageToken?: string; historyId: string };
    try {
      page = await this.#api("GET", "/history?" + query, undefined, signal);
    } catch (error) {
      if (!(error instanceof GmailApiError)) throw error;
      if (token && checkpoint && [400, 404].includes(error.status)) return this.#historyChanges(checkpoint, signal);
      if (error.status !== 404) throw error;
      return { cursor: await this.inboxCursor(signal), messages: [], more: false, reset: true };
    }
    const history = page.history ?? [];
    const ids = new Set(history.flatMap(change => (change.messagesAdded ?? []).map(added => added.message.id)));
    const messages = await this.#inboxHeaders(ids, signal);
    const end = page.nextPageToken ? history.at(-1)?.id ?? checkpoint ?? start : page.historyId;
    if (typeof end !== "string" || !/^\d+$/u.test(end)) throw new Error("Gmail 没有返回下一次收件的进度。");
    const next = page.nextPageToken ? [start, end, encodeURIComponent(page.nextPageToken)].join(":") : end;
    if (page.nextPageToken && next === cursor) throw new Error("Gmail 的邮件分页没有继续。");
    return { cursor: next, messages, more: Boolean(page.nextPageToken) };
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
        snippet: sanitizePlainText(msg.snippet ?? ""),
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
    const { text, attachments } = extractGmailParts(msg.payload);
    const from = headerOf(msg, "From");
    const to = headerOf(msg, "To");
    const cc = headerOf(msg, "Cc");
    const replyTo = headerOf(msg, "Reply-To");
    const subject = headerOf(msg, "Subject");
    const ts = Number(msg.internalDate) || Date.parse(headerOf(msg, "Date")) || 0;
    const date = headerOf(msg, "Date") || (ts ? new Date(ts).toISOString() : "");
    const messageId = headerOf(msg, "Message-ID");
    const wrapped = wrapUntrustedEmail({ account: this.account.alias, id: msg.id, from, to, subject, date }, text || msg.snippet || "", maxChars);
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
      snippet: sanitizePlainText(msg.snippet ?? ""),
      unread: Boolean(msg.labelIds?.includes("UNREAD")),
      hasAttachments: attachments.length > 0,
      ...(msg.labelIds?.includes("DRAFT") ? { draft: true as const } : {}),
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

  async getDraft(draftId: string, signal?: AbortSignal): Promise<MailDraftResult> {
    const { id, message } = await this.#api<{ id: string; message: GmailMessage }>("GET", `/drafts/${encodeURIComponent(draftId)}?format=full`, undefined, signal)
      .catch(() => { throw new Error("无法从 Gmail 读回这封草稿。请检查邮箱中的草稿，或重新起草。"); });
    const part = message.payload;
    const headers = (part?.headers ?? []).map(h => h.name?.toLowerCase() ?? "");
    const extraHeaders = headers.some(h => /^(bcc|sender|reply-to|content-disposition|resent-.*)$/u.test(h));
    const duplicateFields = ["from", "to", "cc", "subject", "content-type", "in-reply-to", "references"]
      .some(h => headers.indexOf(h) !== headers.lastIndexOf(h));
    const charset = /;\s*charset\s*=\s*"?([^;"\s]+)/iu.exec(headerOf(message, "Content-Type"))?.[1] ?? "utf-8";
    if (id !== draftId || part?.mimeType?.toLowerCase() !== "text/plain" || part.filename || part.parts?.length ||
        part.body?.attachmentId || typeof part.body?.data !== "string" || !/^(utf-8|us-ascii)$/iu.test(charset) || extraHeaders || duplicateFields) {
      throw new Error("这封旧草稿无法完整展示，可能含有密送、附件或不支持的格式。请重新起草后再确认。");
    }
    let body: string;
    try {
      const bytes = Buffer.from(part.body.data, "base64url");
      if (bytes.toString("base64url") !== part.body.data.replace(/=+$/u, "")) throw new Error();
      body = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
    } catch { throw new Error("旧草稿的正文无法完整还原，请重新起草。"); }
    const draft = normalizeDraft({
      account: this.account.alias,
      draftId,
      threadId: message.threadId,
      from: headerOf(message, "From"),
      to: headerOf(message, "To"),
      cc: headerOf(message, "Cc"),
      subject: headerOf(message, "Subject"),
      body,
      inReplyTo: headerOf(message, "In-Reply-To") || undefined,
      references: headerOf(message, "References") || undefined,
    });
    if (draft.from !== this.account.email) throw new Error("这封旧草稿的发件人与当前邮箱不符，请重新起草。");
    return draft;
  }

  async updateDraft(draftId: string, opts: { to?: string; cc?: string; subject?: string; body: string }, signal?: AbortSignal): Promise<MailDraftResult> {
    const existing = await this.getDraft(draftId, signal);
    const draft = normalizeDraft({
      ...existing,
      to: opts.to?.trim() || existing.to,
      cc: opts.cc?.trim() ?? existing.cc,
      subject: opts.subject?.trim() || existing.subject,
      body: opts.body,
    });
    const updated = await this.#api<{ id: string; message?: { threadId?: string } }>("PUT", `/drafts/${encodeURIComponent(draftId)}`, {
      id: draftId,
      message: { raw: base64Url(buildRfc2822Message(draft)), threadId: draft.threadId },
    }, signal);
    if (updated.id !== draftId) throw new Error("Gmail returned a different draft ID");
    return { ...draft, threadId: updated.message?.threadId ?? draft.threadId };
  }

  async sendDraft(draft: MailDraftResult, signal?: AbortSignal): Promise<{ account: string; draftId: string; messageId: string; threadId?: string }> {
    if (draft.account !== this.account.alias || draft.from !== this.account.email) throw new MailRejected("发件人与当前邮箱不符，邮件尚未提交。");
    const deadline = AbortSignal.timeout(60_000);
    // Gmail keeps the draft id across edits. Supply the approved content in the send request itself.
    const sent = await this.#api<{ id: string; threadId?: string }>("POST", "/drafts/send", {
      id: draft.draftId,
      message: { raw: base64Url(buildRfc2822Message(normalizeDraft(draft))), threadId: draft.threadId },
    }, signal ? AbortSignal.any([signal, deadline]) : deadline);
    if (typeof sent.id !== "string" || !sent.id.trim()) throw new Error("Gmail 没有返回已发送邮件的编号。");
    return { account: this.account.alias, draftId: draft.draftId, messageId: sent.id, threadId: sent.threadId };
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
