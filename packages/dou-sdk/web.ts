import { lookup } from "node:dns";
import { get as httpGet } from "node:http";
import type { IncomingMessage } from "node:http";
import { get as httpsGet } from "node:https";
import { BlockList, isIP } from "node:net";
import type { LookupFunction } from "node:net";
import { pipeline } from "node:stream";
import { createBrotliDecompress, createGunzip, createInflate } from "node:zlib";

// Shared links are made for phones: Xiaohongshu shows a phone the whole note and sends a desktop browser to its login page.
const phone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
const maxHops = 8;
const maxBytes = 4 << 20;
const limitMs = 20_000;

// A page or a redirect must not reach this computer or the home network.
const inside = new BlockList();
for (const [net, bits] of [["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16],
  ["172.16.0.0", 12], ["192.0.0.0", 24], ["192.168.0.0", 16], ["224.0.0.0", 3]] as const) inside.addSubnet(net, bits, "ipv4");
for (const [net, bits] of [["::", 127], ["64:ff9b::", 96], ["fc00::", 7], ["fe80::", 10], ["ff00::", 8]] as const) inside.addSubnet(net, bits, "ipv6");
const isInside = (address: string) => inside.check(address, isIP(address) === 6 ? "ipv6" : "ipv4");
const refused = () => new Error("refused: the address is on a private network");

// Surge on the primary Mac answers every name with a stand-in from this range and connects to the real address itself, so the
// real one is asked of a public resolver.
const standIn = new BlockList();
standIn.addSubnet("198.18.0.0", 15, "ipv4");
async function realAddresses(host: string) {
  const answers = await Promise.all(["A", "AAAA"].map(async type => {
    const response = await fetch(`https://223.5.5.5/resolve?name=${encodeURIComponent(host)}&type=${type}`, { signal: AbortSignal.timeout(5_000) });
    if (!response.ok) throw new Error(`could not look up ${host}`);
    return ((await response.json()) as { Answer?: { data: string }[] }).Answer ?? [];
  }));
  return answers.flat().map(({ data }) => data).filter(data => isIP(data));
}

// Checked on the address the connection uses, so a name cannot resolve differently between the check and the request.
const publicLookup: LookupFunction = (host, options, done) =>
  lookup(host, { ...options, all: true }, async (error, found) => {
    if (error) return done(error, "", 0);
    try {
      const addresses = found.map(({ address }) => address);
      const real = addresses.some(address => isIP(address) === 4 && standIn.check(address)) ? await realAddresses(host) : addresses;
      if (!real.length || real.some(isInside)) throw refused();
    } catch (reason) {
      return done(reason as Error, "", 0);
    }
    if (options.all) done(null, found);
    else done(null, found[0]!.address, found[0]!.family);
  });

function request(url: URL, cookies: string, signal: AbortSignal) {
  if (url.protocol !== "http:" && url.protocol !== "https:") throw new Error(`cannot open ${url.protocol} links`);
  if (url.port) throw new Error("refused: only the default web ports are opened");
  // An address written in the URL never goes through lookup.
  const host = url.hostname.replace(/^\[|\]$/gu, "");
  if (isIP(host) && isInside(host)) throw refused();
  return new Promise<IncomingMessage>((resolve, reject) => {
    (url.protocol === "https:" ? httpsGet : httpGet)(url, {
      signal, lookup: publicLookup, agent: false, maxHeaderSize: 64 << 10,
      headers: {
        "User-Agent": phone, Accept: "text/html,application/xhtml+xml,text/*;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8", "Accept-Encoding": "gzip, deflate, br",
        ...(cookies ? { Cookie: cookies } : {}),
      },
    }, resolve).on("error", reject);
  });
}

// The proxy drops some connections before they open; the next one usually holds.
async function connected<T>(open: () => Promise<T>) {
  for (let left = 2; ; left--) {
    try { return await open(); } catch (error) {
      if (!left || (error as NodeJS.ErrnoException).code !== "ECONNRESET") throw error;
    }
  }
}

async function read(response: IncomingMessage) {
  const encoding = response.headers["content-encoding"]?.trim().toLowerCase();
  const unpack = encoding === "gzip" ? createGunzip() : encoding === "br" ? createBrotliDecompress() : encoding === "deflate" ? createInflate() : undefined;
  const stream = unpack ? pipeline(response, unpack, () => {}) : response;
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of stream as AsyncIterable<Buffer>) {
    chunks.push(chunk);
    if ((size += chunk.length) > maxBytes) break;
  }
  return Buffer.concat(chunks);
}

async function body(response: IncomingMessage) {
  const bytes = await read(response);
  const charset = /charset=["']?([\w-]+)/iu.exec(response.headers["content-type"] ?? "")?.[1]
    ?? /<meta[^>]{0,200}charset=["']?([\w-]+)/iu.exec(bytes.subarray(0, 4096).toString("latin1"))?.[1];
  try { return new TextDecoder(charset).decode(bytes); } catch { return new TextDecoder().decode(bytes); }
}

export type Page = {
  title: string;
  content: string;
  /** Addresses of the pictures that are part of what the page says. */
  pictures?: string[];
};

/** Whether a page is better read here: only its own data has a note's pictures and comments. */
export const bestReadHere = (address: string) => /(?:^|\.)(?:xiaohongshu|xhslink)\.com$/u.test(new URL(address).hostname);

const formats: [string, (bytes: Buffer) => boolean][] = [
  ["jpeg", bytes => bytes.subarray(0, 3).equals(Buffer.of(0xff, 0xd8, 0xff))],
  ["png", bytes => bytes.subarray(0, 4).equals(Buffer.of(0x89, 0x50, 0x4e, 0x47))],
  ["webp", bytes => bytes.subarray(0, 4).toString("latin1") === "RIFF" && bytes.subarray(8, 12).toString("latin1") === "WEBP"],
];

/** A page's picture as a data: URL, or nothing when it cannot be had: a page is worth reading without one of its pictures. */
export async function readPicture(stop: AbortSignal, address: string) {
  try {
    const signal = AbortSignal.any([stop, AbortSignal.timeout(limitMs)]);
    const response = await connected(() => request(new URL(address), "", signal));
    if (response.statusCode !== 200) { response.destroy(); return; }
    const bytes = await read(response);
    const format = bytes.length <= maxBytes && formats.find(([, matches]) => matches(bytes))?.[0];
    return format ? `data:image/${format};base64,${bytes.toString("base64")}` : undefined;
  } catch {
    stop.throwIfAborted();
  }
}

/** Opens a public page from this computer as a phone's browser and returns its text. */
export async function readPage(stop: AbortSignal, address: string): Promise<Page> {
  const signal = AbortSignal.any([stop, AbortSignal.timeout(limitMs)]);
  // Kept per host for this one page: some sites set a cookie and redirect to themselves until it comes back.
  const jar = new Map<string, Map<string, string>>();
  let url = new URL(address);
  for (let hop = 0; hop < maxHops; hop++) {
    const cookies = jar.get(url.host) ?? new Map<string, string>();
    jar.set(url.host, cookies);
    const response = await connected(() => request(url, [...cookies].map(pair => pair.join("=")).join("; "), signal));
    for (const line of response.headers["set-cookie"] ?? []) {
      const [, name, value] = /^([^=;]+)=([^;]*)/u.exec(line) ?? [];
      if (name) cookies.set(name.trim(), value!.trim());
    }
    const status = response.statusCode ?? 0;
    if (status >= 300 && status < 400 && response.headers.location) {
      response.destroy();
      url = new URL(response.headers.location, url);
      continue;
    }
    if (status !== 200) {
      response.destroy();
      throw new Error(`${url.host} answered HTTP ${status}`);
    }
    const type = response.headers["content-type"]?.split(";")[0]!.trim().toLowerCase() ?? "text/html";
    if (!/^text\/|[/+](?:json|xml)$/u.test(type)) {
      response.destroy();
      throw new Error(`${url.host} sent ${type}, not a page of text`);
    }
    const text = await body(response);
    const page: Page = /html/u.test(type) ? xiaohongshu(url, text) ?? readable(text) : { title: "", content: text.trim() };
    if (!page.content) throw new Error(`${url.host} sent a page with no text: it needs a login or is built by scripts`);
    return page;
  }
  throw new Error("too many redirects");
}

type Person = { userId?: string; nickName?: string; nickname?: string };
type Comment = { content?: string; time?: number; likeCount?: number; user?: Person; subComments?: Comment[] };
type Note = { title?: string; desc?: string; type?: string; time?: number; user?: Person; imageList?: { url?: string }[] };

const day = (time?: number) => time ? new Date(time + 8 * 3600_000).toISOString().slice(0, 10) : "";

// The page draws a note among app buttons and suggestions; the data it was drawn from holds the note alone, with the comments
// it shows before asking for a login.
function xiaohongshu({ hostname }: URL, html: string): Page | undefined {
  if (!/(?:^|\.)xiaohongshu\.com$/u.test(hostname)) return;
  const start = html.indexOf("window.__INITIAL_STATE__=");
  if (start < 0) return;
  const state = html.slice(start + "window.__INITIAL_STATE__=".length, html.indexOf("</script>", start));
  let data: { noteData?: Note; commentData?: { commentCount?: number; comments?: Comment[] } } | undefined;
  try {
    data = (JSON.parse(state.replace(/(?<=[:,[])undefined(?=[,}\]])/gu, "null")) as { noteData?: { data?: typeof data } }).noteData?.data;
  } catch {}
  const note = data?.noteData;
  if (!note?.title && !note?.desc && !note?.imageList?.length) return;
  const name = (user?: Person) => user?.nickName ?? user?.nickname ?? "";
  const pictures = (note.imageList ?? []).flatMap(({ url }) => url ? [url] : []);
  const comments = data?.commentData?.comments ?? [];
  const said = ({ content, time, likeCount, user }: Comment) => {
    const about = [user?.userId && user.userId === note.user?.userId && "作者", day(time), likeCount && `${likeCount} 赞`].filter(Boolean).join("，");
    return `- ${name(user)}（${about}）：${content?.trim() || "（没有文字）"}`;
  };
  const lines = comments.flatMap(comment => [said(comment), ...(comment.subComments ?? []).map(reply => "  " + said(reply))]);
  return {
    title: note.title || "小红书笔记",
    content: [
      [name(note.user) && `作者：${name(note.user)}`, note.time && `发布：${day(note.time)}`].filter(Boolean).join("，"),
      note.desc?.replace(/\[话题\]#/gu, " ").trim(),
      note.type === "video" && "（这是一条视频笔记，只读到文字和封面）",
      lines.length && `评论（共 ${data?.commentData?.commentCount ?? lines.length} 条，不登录能看到这 ${lines.length} 条）：\n${lines.join("\n")}`,
    ].filter(Boolean).join("\n\n"),
    pictures,
  };
}

const unread = new Set(["script", "style", "noscript", "template", "svg", "textarea", "nav", "footer"]);
const blocks = new Set(["address", "article", "aside", "blockquote", "br", "dd", "div", "dl", "dt", "figcaption", "figure", "form", "h1", "h2",
  "h3", "h4", "h5", "h6", "header", "hr", "li", "main", "ol", "p", "pre", "section", "table", "tr", "ul"]);
const named: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", hellip: "…", mdash: "—", ndash: "–",
  lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”", middot: "·", bull: "•", copy: "©" };
const decode = (text: string) => text.replace(/&(?:#(\d{1,7})|#x([\da-f]{1,6})|([a-z]{2,8}));/giu, (whole, decimal?: string, hex?: string, name?: string) => {
  if (name) return named[name] ?? whole;
  const code = decimal ? Number(decimal) : parseInt(hex!, 16);
  return code <= 0x10ffff ? String.fromCodePoint(code) : whole;
});

// One pass that only moves forward: a hostile page in the Core's own process must not be able to stall it.
function readable(html: string) {
  const lower = html.toLowerCase();
  // Once a closing tag is not ahead it never is again, so each name is searched to the end at most once.
  const absent = new Set<string>();
  const closing = (name: string, from: number) => {
    if (absent.has(name)) return -1;
    const at = lower.indexOf(`</${name}`, from);
    if (at < 0) absent.add(name);
    return at;
  };
  let title = "";
  let summary = "";
  let out = "";
  let pre = false;
  const say = (text: string) => { out += pre ? decode(text) : decode(text.replace(/\s+/gu, " ")); };
  let at = 0;
  while (at < html.length) {
    const open = html.indexOf("<", at);
    if (open < 0) { say(html.slice(at)); break; }
    if (open > at) say(html.slice(at, open));
    if (html.startsWith("<!--", open)) {
      const end = html.indexOf("-->", open + 4);
      if (end < 0) break;
      at = end + 3;
      continue;
    }
    if (!/[a-z/!?]/iu.test(html[open + 1] ?? "")) { say("<"); at = open + 1; continue; }
    let end = open + 1;
    for (let quote = ""; end < html.length; end++) {
      const char = html[end]!;
      if (quote) { if (char === quote) quote = ""; }
      else if (char === ">") break;
      else if ((char === '"' || char === "'") && html[end - 1] === "=") quote = char;
    }
    const tag = html.slice(open, end + 1);
    at = end + 1;
    const [, close, raw] = /^<(\/?)([a-z][a-z0-9-]*)/iu.exec(tag) ?? [];
    const name = raw?.toLowerCase();
    if (!name) continue;
    if (!close && name === "title" && !title) {
      const stop = closing(name, at);
      if (stop >= 0) { title = decode(html.slice(at, stop)).replace(/\s+/gu, " ").trim(); at = stop; }
    } else if (!close && unread.has(name)) {
      const stop = closing(name, at);
      if (stop >= 0) at = stop;
      else if (name !== "nav" && name !== "footer") break;
    } else if (name === "meta" && !summary && tag.length < 8192 && /\s(?:name|property)=["']?(?:og:)?description["'\s/>]/iu.test(tag)) {
      const [, double, single] = /\scontent=(?:"([^"]*)"|'([^']*)')/iu.exec(tag) ?? [];
      summary = decode(double ?? single ?? "").trim();
    } else if (blocks.has(name)) {
      out += "\n";
      if (name === "pre") pre = !close;
      else if (!close && name === "li") out += "- ";
      else if (!close && /^h[1-6]$/u.test(name)) out += "#".repeat(Number(name[1])) + " ";
    } else if (name === "td" || name === "th") out += " ";
  }
  const text = out.split("\n").map(line => line.trimEnd()).filter(line => !/^[\s#-]*$/u.test(line)).join("\n").trim();
  return { title, content: text && summary && !text.includes(summary) ? `${summary}\n\n${text}` : text || summary };
}
