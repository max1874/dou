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

const entities: Record<string, string> = { nbsp: " ", zwnj: "", zwj: "", shy: "", amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };

// In one pass, so that a written-out "&amp;lt;" stays the "&lt;" its author meant.
export function decodeHtmlEntities(text: string): string {
  return text.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(nbsp|zwnj|zwj|shy|amp|lt|gt|quot|apos));/giu, (_m, hex?: string, dec?: string, name?: string) => {
    if (name) return entities[name.toLowerCase()]!;
    const code = hex ? parseInt(hex, 16) : parseInt(dec!, 10);
    return code <= 0x10ffff && (code < 0xd800 || code > 0xdfff) ? String.fromCodePoint(code) : "";
  });
}

const unread = new Set(["script", "style", "noscript", "template", "svg", "title"]);
const empty = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]);
const blocks = new Set(["p", "div", "li", "tr", "table", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "section", "article", "pre"]);
// What an opening tag closes when the mail left it open, and where the search for it stops.
const closes: Record<string, string[]> = { p: ["p"], li: ["li"], td: ["td", "th"], th: ["td", "th"], tr: ["tr"] };
const containers = new Set(["table", "ul", "ol"]);

type Look = { gone: boolean; tiny: boolean; unseen: boolean; color: string; background: string };
type Open = { name: string; look: Look; href?: string; from: number; pictures: number };

const seen = ({ gone, tiny, unseen, color, background }: Look) => !gone && !tiny && !unseen && color !== background && color !== "transparent";

// A CSS or HTML color, one spelling for each: "#rrggbb", "transparent", or the name as written.
function colorOf(value: string): string {
  const color = value.toLowerCase().replace(/\s+/gu, "");
  if (/^#(?:...0|.{6}00)$/u.test(color)) return "transparent";
  const [, r, g, b] = /^#(.)(.)(.).?$/u.exec(color) ?? [];
  if (r) return `#${r}${r}${g}${g}${b}${b}`;
  if (/^rgba\((?:\d+,){3}0?\.?0*\)$/u.test(color)) return "transparent";
  if (/^#.{8}$/u.test(color)) return color.slice(0, 7);
  const rgb = /^rgba?\((\d+),(\d+),(\d+)/u.exec(color);
  if (rgb) return "#" + rgb.slice(1).map(part => Number(part).toString(16).padStart(2, "0")).join("");
  return color === "white" ? "#ffffff" : color === "black" ? "#000000" : color;
}

// HTML's own color attributes may leave out the "#".
const legacyColor = (value = "") => value.toLowerCase().replace(/^(?=(?:[0-9a-f]{3}){1,2}$)/u, "#");

// A tag's attributes, the first of a name winning as in a browser.
function attributesOf(tag: string): Map<string, string> {
  const found = new Map<string, string>();
  for (const [, raw, double, single, bare] of tag.replace(/^<[^\s/>]+/u, "")
    .matchAll(/([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/gu)) {
    const name = raw!.toLowerCase();
    if (!found.has(name)) found.set(name, decodeHtmlEntities(double ?? single ?? bare ?? "").trim());
  }
  return found;
}

// How an element looks, from its own attributes and what it inherits.
function lookOf(name: string, attributes: Map<string, string>, parent: Look): Look {
  const own = { ...parent };
  if (attributes.has("hidden")) own.gone = true;
  const paint = (value: string) => {
    const color = /url\(|gradient/u.test(value) ? "picture" : colorOf(/#[0-9a-f]+|rgba?\([^)]*\)|\b(?:white|black)\b/u.exec(value)?.[0] ?? /^[a-z]+/u.exec(value)?.[0] ?? "transparent");
    if (!/^(?:transparent|none|inherit|initial|unset)$/u.test(color)) own.background = color;
  };
  paint(legacyColor(attributes.get("bgcolor")));
  if (name === "font" && attributes.get("color")) own.color = colorOf(legacyColor(attributes.get("color")));
  const flat: Record<string, boolean> = {};
  let overflow = "";
  for (const declaration of (attributes.get("style") ?? "").toLowerCase().split(";")) {
    const colon = declaration.indexOf(":");
    const property = declaration.slice(0, Math.max(colon, 0)).trim();
    const value = declaration.slice(colon + 1).replace(/!\s*important/u, "").trim();
    if (!property || !value || value === "inherit" || value === "unset") continue;
    const zero = Number.parseFloat(value) === 0;
    if (property === "display" && value === "none" || property === "opacity" && zero) own.gone = true;
    else if (property === "visibility") own.unseen = value === "hidden" || value === "collapse";
    // Mail builders set 0 on a cell and a real size on the words in it; a relative size of nothing is still nothing.
    else if (property === "font-size") own.tiny = zero || parent.tiny && /(?:[^r]em|%)$/u.test(value);
    else if (property === "max-height" || property === "height") flat[property] = zero;
    else if (property === "overflow") overflow = value;
    else if (property === "color") own.color = colorOf(value);
    else if (property === "background" || property === "background-color") paint(value);
  }
  if (overflow === "hidden" && (flat.height || flat["max-height"])) own.gone = true;
  return own;
}

// An email's HTML as the text a person would see in it, each link followed by its address. Text styled so that nobody sees it
// is a common way to slip a model instructions: it is left out, and counted. Until 2026-12-25 this was a pattern over the
// source, which took a white page background for white text and dropped every link: a TestFlight invitation came out empty.
// One pass that only moves forward, so a hostile mail cannot stall the Core.
export function htmlToSafeText(html: string): { text: string; hidden: number } {
  const stack: Open[] = [];
  const open = new Map<string, number>();
  const linked = new Set<string>();
  // Pieces, not one growing string: reading back a link's words would copy all of it each time.
  const out: string[] = [];
  let hidden = 0, pictures = 0;
  const now = (): Look => stack.at(-1)?.look ?? { gone: false, tiny: false, unseen: false, color: "#000000", background: "#ffffff" };
  const say = (source: string, look = now()) => {
    const text = decodeHtmlEntities(source.replace(/\s+/gu, " "));
    if (seen(look)) out.push(text);
    else hidden += sanitizePlainText(text).length;
  };
  const pop = () => {
    const { name, look, href, from, pictures: before } = stack.pop()!;
    open.set(name, open.get(name)! - 1);
    if (!href) return;
    const words = out.slice(from).join("").split(/\s+/u).filter(Boolean);
    // Words that are the address itself need no other. A picture without words links too, unless that address already stands.
    if (words.length ? words.some(word => [word, word + "/", "mailto:" + word].includes(href)) : linked.has(href) || pictures === before && !seen(look)) return;
    out.push(` <${href}>`);
    linked.add(href);
  };
  for (let at = 0; at < html.length;) {
    const start = html.indexOf("<", at);
    if (start < 0) { say(html.slice(at)); break; }
    if (start > at) say(html.slice(at, start));
    if (html.startsWith("<!--", start)) {
      const end = html.indexOf("-->", start + 4);
      if (end < 0) break;
      at = end + 3;
      continue;
    }
    if (!/[a-z/!?]/iu.test(html[start + 1] ?? "")) { say("<"); at = start + 1; continue; }
    let end = start + 1;
    for (let quote = "", before = ""; end < html.length; end++) {
      const char = html[end]!;
      if (quote) { if (char === quote) quote = ""; }
      else if (char === ">") break;
      else if ((char === '"' || char === "'") && before === "=") quote = char;
      if (char.trim()) before = char;
    }
    const tag = html.slice(start, end + 1);
    at = end + 1;
    const [, close, raw] = /^<(\/?)([a-z][a-z0-9:-]*)/iu.exec(tag) ?? [];
    const name = raw?.toLowerCase();
    if (!name) continue;
    if (close) {
      if (open.get(name)) {
        while (stack.at(-1)!.name !== name) pop();
        pop();
      }
      if (blocks.has(name)) out.push("\n");
      continue;
    }
    if (name === "svg" && tag.endsWith("/>")) continue;
    if (unread.has(name)) {
      const closing = new RegExp(`</${name}(?=[\\s/>])`, "giu");
      closing.lastIndex = at;
      const found = closing.exec(html);
      if (!found) break;
      at = found.index;
      continue;
    }
    if (closes[name]?.some(other => open.get(other))) {
      const left = stack.findLastIndex(item => containers.has(item.name) || closes[name]!.includes(item.name));
      if (left >= 0 && !containers.has(stack[left]!.name)) while (stack.length > left) pop();
    }
    if (name === "br" || blocks.has(name)) out.push("\n");
    else if (name === "td" || name === "th") out.push(" ");
    const attributes = attributesOf(tag);
    if (name === "img") {
      // Neither the size nor the color of the words around it hides a picture.
      const look = { ...lookOf(name, attributes, now()), tiny: false, color: "picture" };
      if (seen(look)) pictures++;
      say(attributes.get("alt") ?? "", look);
    }
    if (empty.has(name) || name.includes(":") && tag.endsWith("/>")) continue;
    // No real mail nests this deep; in one that does, each tag could cost a search through all the others.
    if (stack.length >= 512) { hidden += html.length - at; break; }
    const url = name === "a" ? attributes.get("href") ?? "" : "";
    const href = /^(?:https?|mailto):/iu.test(url) && URL.canParse(url) ? new URL(url).href : undefined;
    stack.push({ name, look: lookOf(name, attributes, now()), href, from: out.length, pictures });
    open.set(name, (open.get(name) ?? 0) + 1);
  }
  while (stack.length) pop();
  return { text: sanitizePlainText(out.join("").replace(/[ \t]+/gu, " ").replace(/ ?\n ?/gu, "\n")), hidden };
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
  // Cut between words: half a link looks like a whole one.
  const slice = truncated ? clean.slice(0, maxChars).replace(/\S{1,4000}$/u, "") + `\n...[truncated: ${clean.length} characters in all, --max-chars ${clean.length} reads them]` : clean;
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

// Resolve display names once, before preview. The MIME headers then name the same mailboxes.
function addresses(value: string): string[] {
  const list = value.trim();
  const mailbox = /(?:(?:"(?:[^"\\]|\\.)*"\s*|[^",<>:;@\\()[\]]*)<([^<>]+)>|([^\s<>,]+))\s*(?:,\s*|$)/yu;
  const address = /^[A-Z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[A-Z0-9!#$%&'*+/=?^_`{|}~-]+)*@[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?)*$/i;
  const result: string[] = [];
  if (list.endsWith(",")) throw new Error("邮箱地址列表不完整，请补全后重新起草。");
  while (mailbox.lastIndex < list.length) {
    const match = mailbox.exec(list);
    const addr = match?.[1] ?? match?.[2] ?? "";
    if (!address.test(addr)) throw new Error("邮箱地址格式无法确认。请使用完整邮箱地址，多人之间用逗号分隔。");
    result.push(addr);
  }
  return result;
}

// A send that failed before anything reached the provider: the draft can be approved again.
export class NotSent extends Error {}

export function normalizeDraft<T extends DraftFields>(draft: T): T {
  for (const field of [draft.from, draft.to, draft.cc, draft.subject, draft.inReplyTo ?? "", draft.references ?? ""]) {
    if (typeof field !== "string" || /[\x00-\x1f\x7f]/u.test(field)) throw new Error("草稿的邮件头格式无法确认，请重新起草。");
  }
  const from = addresses(draft.from);
  const to = addresses(draft.to);
  if (from.length !== 1 || !to.length || !draft.subject.trim() || typeof draft.body !== "string" || !draft.body.trim()) {
    throw new Error("邮件需要一个发件人，以及明确的收件人、主题和正文。");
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
