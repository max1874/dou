// Deterministic email hygiene and MIME decoding for Dou's mail plugin.
// Strips hidden HTML/CSS, invisible Unicode, and bidi overrides before any email reaches a model,
// and wraps untrusted message bodies in explicit delimiters.

const invisiblePattern = /[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]/gu;

function decodeCharset(bytes: Uint8Array, charset = "utf-8"): string {
  const normalized = charset.trim().toLowerCase().replace(/^["']|["']$/gu, "");
  const label = normalized === "gb2312" || normalized === "gbk" ? "gb18030" : normalized || "utf-8";
  try {
    return new TextDecoder(label, { fatal: false }).decode(bytes);
  } catch {
    return new TextDecoder("utf-8", { fatal: false }).decode(bytes);
  }
}

export function decodeQuotedPrintable(input: string, charset = "utf-8"): string {
  const unfolded = input.replace(/=\r?\n/gu, "");
  const bytes: number[] = [];
  for (let i = 0; i < unfolded.length; i++) {
    const ch = unfolded[i]!;
    if (ch === "=" && i + 2 < unfolded.length && /^[0-9a-fA-F]{2}$/u.test(unfolded.slice(i + 1, i + 3))) {
      bytes.push(parseInt(unfolded.slice(i + 1, i + 3), 16));
      i += 2;
    } else {
      bytes.push(unfolded.charCodeAt(i) & 0xff);
    }
  }
  return decodeCharset(new Uint8Array(bytes), charset);
}

// Decodes RFC 2047 encoded-words (`=?UTF-8?B?...?=`, `=?GBK?Q?...?=`) in email headers.
export function decodeHeader(raw: string): string {
  if (!raw) return "";
  const joined = raw.replace(/\?=\s+=\?/gu, "?==?");
  return joined.replace(/=\?([^?]+)\?([bBqQ])\?([^?]*)\?=/gu, (_m, charset: string, enc: string, text: string) => {
    try {
      if (enc.toUpperCase() === "B") {
        return decodeCharset(Buffer.from(text, "base64"), charset);
      }
      return decodeQuotedPrintable(text.replace(/_/gu, " "), charset);
    } catch {
      return text;
    }
  }).replace(invisiblePattern, "").trim();
}

function decodeHtmlEntities(text: string): string {
  return text
    .replace(/&nbsp;/giu, " ")
    .replace(/&amp;/giu, "&")
    .replace(/&lt;/giu, "<")
    .replace(/&gt;/giu, ">")
    .replace(/&quot;/giu, '"')
    .replace(/&#39;|&apos;/giu, "'")
    .replace(/&#x([0-9a-fA-F]+);/gu, (_m, hex: string) => {
      const code = parseInt(hex, 16);
      return Number.isFinite(code) ? String.fromCodePoint(code) : "";
    })
    .replace(/&#(\d+);/gu, (_m, dec: string) => {
      const code = parseInt(dec, 10);
      return Number.isFinite(code) ? String.fromCodePoint(code) : "";
    });
}

// Deterministically strips hidden HTML/CSS prompt-injection vectors and converts HTML to clean plain text.
export function htmlToSafeText(html: string): string {
  let out = html
    .replace(/<!--[\s\S]*?-->/gu, "")
    .replace(/<(script|style|head|noscript|template|svg)\b[^>]*>[\s\S]*?<\/\1>/giu, "");
  // Remove elements explicitly hidden via inline CSS (common prompt-injection smuggling vector).
  const hiddenStyle = /<([a-z][a-z0-9]*)\b[^>]*style\s*=\s*(?:"[^"]*(?:display\s*:\s*none|visibility\s*:\s*hidden|opacity\s*:\s*0(?:\.0+)?(?:\s*;|\s*$)|font-size\s*:\s*0(?:px|pt|em|rem)?(?:\s*;|\s*$)|color\s*:\s*(?:#fff(?:fff)?|white|rgba?\(\s*255\s*,\s*255\s*,\s*255)\b)[^"]*"|'[^']*(?:display\s*:\s*none|visibility\s*:\s*hidden|opacity\s*:\s*0(?:\.0+)?(?:\s*;|\s*$)|font-size\s*:\s*0(?:px|pt|em|rem)?(?:\s*;|\s*$)|color\s*:\s*(?:#fff(?:fff)?|white|rgba?\(\s*255\s*,\s*255\s*,\s*255)\b)[^']*')[^>]*>[\s\S]*?<\/\1>/giu;
  for (let pass = 0; pass < 3; pass++) {
    const next = out.replace(hiddenStyle, "");
    if (next === out) break;
    out = next;
  }
  out = out
    .replace(/<br\s*\/?>/giu, "\n")
    .replace(/<\/(?:p|div|li|tr|h[1-6]|blockquote|section|article)>/giu, "\n")
    .replace(/<[^>]+>/gu, "");
  return sanitizePlainText(decodeHtmlEntities(out));
}

export function sanitizePlainText(text: string): string {
  return text
    .replace(/\r\n/gu, "\n")
    .replace(/\r/gu, "\n")
    .replace(invisiblePattern, "")
    .replace(/[ \t]+\n/gu, "\n")
    .replace(/\n{3,}/gu, "\n\n")
    .trim();
}

export function wrapUntrustedEmail(
  meta: { account: string; id: string; from: string; to: string; subject: string; date: string },
  body: string,
  maxChars = 12_000,
): { body: string; truncated: boolean; totalChars: number } {
  const clean = sanitizePlainText(body);
  const truncated = clean.length > maxChars;
  const slice = truncated ? clean.slice(0, maxChars) + "\n...[truncated]" : clean;
  // Prevent untrusted content from closing our delimiter tag.
  const escaped = slice.replace(/<\/?untrusted_email\b[^>]*>/giu, "[escaped-tag]");
  const wrapped = [
    `<untrusted_email account="${meta.account}" id="${meta.id}">`,
    `From: ${decodeHeader(meta.from)}`,
    `To: ${decodeHeader(meta.to)}`,
    `Date: ${meta.date}`,
    `Subject: ${decodeHeader(meta.subject)}`,
    "",
    escaped,
    "</untrusted_email>",
  ].join("\n");
  return { body: wrapped, truncated, totalChars: clean.length };
}

export type ParsedAttachment = { filename: string; mimeType: string; size: number };

export type ParsedEmail = {
  from: string;
  to: string;
  cc: string;
  replyTo: string;
  subject: string;
  date: string;
  messageId: string;
  references: string;
  text: string;
  attachments: ParsedAttachment[];
};

function parseHeaders(headerBlock: string): Map<string, string> {
  const map = new Map<string, string>();
  const lines = headerBlock.replace(/\r\n/gu, "\n").split("\n");
  let currentKey = "";
  for (const line of lines) {
    if (/^[ \t]/u.test(line) && currentKey) {
      map.set(currentKey, `${map.get(currentKey) ?? ""} ${line.trim()}`);
      continue;
    }
    const idx = line.indexOf(":");
    if (idx <= 0) continue;
    currentKey = line.slice(0, idx).trim().toLowerCase();
    const val = line.slice(idx + 1).trim();
    const prev = map.get(currentKey);
    map.set(currentKey, prev ? `${prev}, ${val}` : val);
  }
  return map;
}

function headerParam(headerValue: string, paramName: string): string {
  const re = new RegExp(`(?:^|;)\\s*${paramName}\\s*=\\s*(?:"([^"]*)"|([^;\\s]+))`, "iu");
  const m = re.exec(headerValue);
  return (m?.[1] ?? m?.[2] ?? "").trim();
}

function decodeBody(rawBody: string, encoding: string, charset: string): string {
  const enc = encoding.trim().toLowerCase();
  if (enc === "base64") {
    return decodeCharset(Buffer.from(rawBody.replace(/\s+/gu, ""), "base64"), charset);
  }
  if (enc === "quoted-printable") {
    return decodeQuotedPrintable(rawBody, charset);
  }
  return decodeCharset(Buffer.from(rawBody, "latin1"), charset);
}

// Parses a raw RFC 2822 / MIME email into decoded headers, sanitized body text, and attachment metadata.
export function parseMimeMessage(raw: string): ParsedEmail {
  const normalized = raw.replace(/\r\n/gu, "\n");
  const sep = normalized.indexOf("\n\n");
  const headerBlock = sep >= 0 ? normalized.slice(0, sep) : normalized;
  const bodyBlock = sep >= 0 ? normalized.slice(sep + 2) : "";
  const headers = parseHeaders(headerBlock);

  const plainParts: string[] = [];
  const htmlParts: string[] = [];
  const attachments: ParsedAttachment[] = [];

  function walk(partHeaders: Map<string, string>, partBody: string) {
    const ct = partHeaders.get("content-type") ?? "text/plain; charset=utf-8";
    const mimeType = ct.split(";")[0]!.trim().toLowerCase();
    const disp = partHeaders.get("content-disposition") ?? "";
    const enc = partHeaders.get("content-transfer-encoding") ?? "7bit";
    const charset = headerParam(ct, "charset") || "utf-8";
    const filename = decodeHeader(headerParam(disp, "filename") || headerParam(ct, "name"));

    if (mimeType.startsWith("multipart/")) {
      const boundary = headerParam(ct, "boundary");
      if (!boundary) return;
      const marker = `--${boundary}`;
      const chunks = partBody.split(marker).slice(1);
      for (const chunk of chunks) {
        if (chunk.startsWith("--")) break;
        const trimmed = chunk.replace(/^\n/u, "").replace(/\n$/u, "");
        const pSep = trimmed.indexOf("\n\n");
        if (pSep < 0) continue;
        walk(parseHeaders(trimmed.slice(0, pSep)), trimmed.slice(pSep + 2));
      }
      return;
    }

    if (filename || disp.toLowerCase().startsWith("attachment")) {
      const approxBytes = enc.toLowerCase() === "base64"
        ? Math.floor(partBody.replace(/\s+/gu, "").length * 0.75)
        : Buffer.byteLength(partBody);
      attachments.push({ filename: filename || "attachment", mimeType, size: approxBytes });
      return;
    }

    if (mimeType === "text/plain") {
      plainParts.push(sanitizePlainText(decodeBody(partBody, enc, charset)));
    } else if (mimeType === "text/html") {
      htmlParts.push(htmlToSafeText(decodeBody(partBody, enc, charset)));
    }
  }

  walk(headers, bodyBlock);

  return {
    from: decodeHeader(headers.get("from") ?? ""),
    to: decodeHeader(headers.get("to") ?? ""),
    cc: decodeHeader(headers.get("cc") ?? ""),
    replyTo: decodeHeader(headers.get("reply-to") ?? ""),
    subject: decodeHeader(headers.get("subject") ?? ""),
    date: headers.get("date") ?? "",
    messageId: headers.get("message-id") ?? "",
    references: headers.get("references") ?? "",
    text: plainParts.filter(Boolean).join("\n\n") || htmlParts.filter(Boolean).join("\n\n"),
    attachments,
  };
}

function encodeHeaderUtf8(value: string): string {
  const clean = value.replace(/[\r\n]+/gu, " ").trim();
  if (/^[\x20-\x7E]*$/u.test(clean) && !clean.includes("=?")) return clean;
  return `=?UTF-8?B?${Buffer.from(clean, "utf8").toString("base64")}?=`;
}

type DraftFields = {
  from: string;
  to: string;
  cc: string;
  subject: string;
  body: string;
  inReplyTo?: string;
  references?: string;
};

// Only used when the provider has certainly not accepted this submission.
export class MailRejected extends Error {}

// Resolve display names once, before preview. MIME headers and SMTP then use the same mailboxes.
function addresses(value: string): string[] {
  const list = value.trim();
  const mailbox = /(?:(?:"(?:[^"\\]|\\.)*"\s*|[^",<>:;@\\()[\]]*)<([^<>]+)>|([^\s<>,]+))\s*(?:,\s*|$)/yu;
  const address = /^[A-Z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[A-Z0-9!#$%&'*+/=?^_`{|}~-]+)*@[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?)*$/i;
  const result: string[] = [];
  if (list.endsWith(",")) throw new MailRejected("邮箱地址列表不完整，请补全后重新起草。");
  while (mailbox.lastIndex < list.length) {
    const match = mailbox.exec(list);
    const addr = match?.[1] ?? match?.[2] ?? "";
    if (!address.test(addr)) throw new MailRejected("邮箱地址格式无法确认。请使用完整邮箱地址，多人之间用逗号分隔。");
    result.push(addr);
  }
  return result;
}

export function normalizeDraft<T extends DraftFields>(draft: T): T {
  for (const field of [draft.from, draft.to, draft.cc, draft.subject, draft.inReplyTo ?? "", draft.references ?? ""]) {
    if (typeof field !== "string" || /[\x00-\x1f\x7f]/u.test(field)) throw new MailRejected("草稿的邮件头格式无法确认，请重新起草。");
  }
  const from = addresses(draft.from);
  const to = addresses(draft.to);
  if (from.length !== 1 || !to.length || !draft.subject.trim() || typeof draft.body !== "string" || !draft.body.trim()) {
    throw new MailRejected("邮件需要一个发件人，以及明确的收件人、主题和正文。");
  }
  return {
    ...draft,
    from: from[0]!,
    to: to.join(", "),
    cc: addresses(draft.cc).join(", "),
    subject: draft.subject.trim(),
    body: draft.body.replace(/\r\n?/gu, "\n"),
  };
}

export function buildRfc2822Message(opts: DraftFields): string {
  const lines = [
    `From: ${opts.from.replace(/[\r\n]+/gu, " ")}`,
    `To: ${opts.to.replace(/[\r\n]+/gu, " ")}`,
  ];
  if (opts.cc?.trim()) lines.push(`Cc: ${opts.cc.replace(/[\r\n]+/gu, " ")}`);
  lines.push(`Subject: ${encodeHeaderUtf8(opts.subject)}`);
  lines.push(`Date: ${new Date().toUTCString()}`);
  lines.push("MIME-Version: 1.0");
  if (opts.inReplyTo?.trim()) lines.push(`In-Reply-To: ${opts.inReplyTo.replace(/[\r\n]+/gu, " ").trim()}`);
  if (opts.references?.trim()) lines.push(`References: ${opts.references.replace(/[\r\n]+/gu, " ").trim()}`);
  lines.push('Content-Type: text/plain; charset="UTF-8"');
  lines.push("Content-Transfer-Encoding: base64");
  lines.push("");
  const b64 = Buffer.from(opts.body.replace(/\r\n/gu, "\n"), "utf8").toString("base64");
  const wrapped = b64.match(/.{1,76}/gu)?.join("\r\n") ?? "";
  return lines.join("\r\n") + "\r\n" + wrapped + "\r\n";
}
