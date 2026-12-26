import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import type { IncomingMessage, ServerResponse } from "node:http";
import { join } from "node:path";
import { Devices, writeWhole } from "./devices.ts";
import { errorMessage } from "./harness.ts";
import { openRelay } from "./relay.ts";
import { StateError } from "./state.ts";

// What the macOS, iPhone and Android apps may ask of the service (docs/apps.md). Each answers JSON; an Error is the app's
// to show.
export type Routes = {
  snapshot(): unknown;
  history?(query: { before?: number; q?: string; day?: string; topic?: string; limit?: number }): unknown;
  // `quote` names the message it replies to: the item it is in, and whether it is Max's words or Dou's answer there.
  message(text: string, images: Buffer[], files: { name: string; data: Buffer }[], topic?: string, quote?: AppQuote): Promise<unknown>;
  image(name: string): Promise<unknown>;
  stop(task: number): unknown;
  answer(task: number, text: string): Promise<unknown>;
  retry(task: number): unknown;
  undo(task: number): Promise<unknown>;
  job(key: string, action: "pause" | "resume" | "delete" | "run"): Promise<unknown>;
  // Max did the thing a job reminds him of, or takes that back; `due` is the time of it his list shows.
  tick(key: string, due: number, done: boolean): Promise<unknown>;
  schedule(): Promise<unknown>;
  // Max has seen everything Dou said up to `at`, the time an `unread` event gave.
  read(at: number): unknown;
  // What each of a job's latest runs said, newest first.
  runs(job: string): Promise<unknown>;
  note(path: string, source?: string): Promise<unknown>;
  notes(query: string): Promise<unknown>;
  // What Dou last wrote down, and the last pictures Max sent.
  recent(): Promise<unknown>;
  pushRegister?(token: string, env: string | undefined, device: string): unknown;
  pushForget?(device: string): void;
  transcribe?(audio: Buffer): Promise<unknown>;
  topics?: {
    list(): unknown;
    create(input: { name: string; icon?: string; instructions?: string }): unknown;
    update(id: string, patch: { name?: string; icon?: string; instructions?: string }): unknown;
    remove(id: string): unknown;
  };
  plugins?: {
    list(): unknown;
    handle(method: string, pathname: string, query: URLSearchParams, body: () => Promise<unknown>, requireLocal: () => void): Promise<{ found: true; data: unknown } | { found: false }>;
  };
};

export type AppQuote = { id: string; from: "dou" | "user" };

// One event of the stream, to whoever listens: an HTTP stream, or a phone through the relay.
export type Listener = (type: string, data: unknown) => void;

// A request as the relay carries it (docs/relay.md), answered like the same request over HTTP.
export type Call = { method: string; path: string; token?: string; body?: Record<string, unknown> };

// A message may carry photos, base64 in the body, and must fit in one relay frame (16 MiB, docs/relay.md) with its envelope.
const maxBody = 12 << 20;

class NotFound extends Error {}
class PrimaryMacOnly extends Error {}
class Removed extends Error {}

// Buffer.from skips characters that are not base64, so a damaged image would pass as a shorter one.
const base64 = /^[A-Za-z0-9+/]*={0,2}$/u;
const imageName = /^[0-9a-f]{32}\.jpg$/u;

async function body(request: IncomingMessage) {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request as AsyncIterable<Buffer>) {
    size += chunk.length;
    if (size > maxBody) throw new Error("这条消息太大了，图片、文件或文字少一些再发");
    chunks.push(chunk);
  }
  // Decoded whole, so a character split between chunks stays intact.
  try {
    return JSON.parse(Buffer.concat(chunks).toString() || "{}") as Call["body"];
  } catch {
    // V8's parse error may include the submitted text, including a credential.
    throw new Error("提交的内容不是有效的 JSON。");
  }
}

// Who asks, and the devices it may ask about.
type Asking = { device: string; local: boolean; devices: Devices; link: () => string | null };

// What Max does with a device in his hands, unlike what its app asks by itself.
const byHand = /^POST \/v1\/(messages|read|transcribe|tasks\/\d+\/answer)$/u;

// One route of the interface, whichever way the request came.
async function answer(routes: Routes, method: string, url: string, body: () => Promise<Call["body"]>, { device, local, devices, link }: Asking) {
  const { pathname, searchParams } = new URL(url, "http://dou");
  const route = `${method} ${pathname}`;
  const task = /^POST \/v1\/tasks\/(\d+)\/(stop|undo|retry|answer)$/u.exec(route);
  const job = /^POST \/v1\/jobs\/([0-9a-f]{24})\/(pause|resume|delete|run)$/u.exec(route);
  const tick = /^POST \/v1\/jobs\/([0-9a-f]{24})\/(tick|untick)$/u.exec(route);
  const runs = /^GET \/v1\/jobs\/([0-9a-f]{24})\/runs$/u.exec(route);
  const topicRoute = /^(PATCH|DELETE) \/v1\/topics\/([a-z0-9-]+)$/u.exec(route);
  const removed = /^DELETE \/v1\/devices\/([0-9a-f-]{36})$/u.exec(route);
  if (byHand.test(route)) devices.hold(device, true);
  if (route === "GET /v1/snapshot") return { ...routes.snapshot() as object, devices: devices.list() };
  if (route === "POST /v1/devices") return devices.introduce(device, await body() ?? {});
  if (route === "POST /v1/devices/hold") {
    const { held } = await body() ?? {};
    if (typeof held !== "boolean") throw new Error("send { held }");
    devices.hold(device, held);
    return { ok: true };
  }
  if (route === "GET /v1/devices/link") return { link: link() };
  if (removed) {
    if (!devices.removable(removed[1]!)) throw new NotFound();
    // Its pushes first: should the rest fail, the removal can be asked for again.
    routes.pushForget?.(removed[1]!);
    devices.remove(removed[1]!);
    return { ok: true };
  }
  if (route === "GET /v1/history" && routes.history) {
    const rawBefore = searchParams.get("before");
    const rawLimit = searchParams.get("limit");
    const before = rawBefore && /^\d+$/u.test(rawBefore) ? Number(rawBefore) : undefined;
    const limit = rawLimit && /^\d+$/u.test(rawLimit) ? Math.min(Math.max(Number(rawLimit), 1), 100) : undefined;
    return routes.history({
      before,
      q: searchParams.get("q") ?? undefined,
      day: searchParams.get("day") ?? undefined,
      topic: searchParams.get("topic") ?? undefined,
      limit,
    });
  }
  if (route === "GET /v1/schedule") return routes.schedule();
  if (route === "POST /v1/read") {
    const { at } = await body() ?? {};
    if (typeof at !== "number") throw new Error("send { at }");
    return routes.read(at);
  }
  if (route === "GET /v1/topics" && routes.topics) return { topics: routes.topics.list() };
  if (route === "POST /v1/topics" && routes.topics) {
    const raw = await body() ?? {};
    if (typeof raw.name !== "string") throw new Error("send { name, icon?, instructions? }");
    return { topic: routes.topics.create({
      name: raw.name,
      icon: typeof raw.icon === "string" ? raw.icon : undefined,
      instructions: typeof raw.instructions === "string" ? raw.instructions : undefined,
    }) };
  }
  if (topicRoute && routes.topics) {
    if (topicRoute[1] === "DELETE") return { ok: routes.topics.remove(topicRoute[2]!) };
    const raw = await body() ?? {};
    return { topic: routes.topics.update(topicRoute[2]!, {
      name: typeof raw.name === "string" ? raw.name : undefined,
      icon: typeof raw.icon === "string" ? raw.icon : undefined,
      instructions: typeof raw.instructions === "string" ? raw.instructions : undefined,
    }) };
  }
  if (route === "GET /v1/plugins" && routes.plugins) return { plugins: routes.plugins.list() };
  if (pathname.startsWith("/v1/plugins/") && routes.plugins) {
    const handled = await routes.plugins.handle(method, pathname, searchParams, body, () => {
      if (!local) throw new PrimaryMacOnly("请在运行 Dou 的主 Mac 上设置。");
    });
    if (handled.found) return handled.data;
  }
  if (route === "GET /v1/note") return routes.note(searchParams.get("path") ?? "", searchParams.get("source") ?? undefined);
  if (route === "GET /v1/notes") return routes.notes(searchParams.get("q") ?? "");
  if (route === "GET /v1/recent") return routes.recent();
  if (route === "GET /v1/image") {
    const name = searchParams.get("name") ?? "";
    if (!imageName.test(name)) throw new NotFound();
    return routes.image(name);
  }
  if (route === "POST /v1/push/register" && routes.pushRegister) {
    const { token, env } = await body() ?? {};
    if (typeof token !== "string" || (env !== undefined && typeof env !== "string")) {
      throw new Error("send { token, env?: 'production' | 'sandbox' }");
    }
    return routes.pushRegister(token, env, device);
  }
  if (route === "POST /v1/transcribe" && routes.transcribe) {
    const { data } = await body() ?? {};
    if (typeof data !== "string" || !data || !base64.test(data)) throw new Error("send { data: '<base64 WAV>' }");
    return routes.transcribe(Buffer.from(data, "base64"));
  }
  if (route === "POST /v1/messages") {
    const { text = "", images = [], files = [], topic, quote } = await body() ?? {};
    const encoded = (data: unknown) => typeof data === "string" && base64.test(data);
    if (typeof text !== "string" || !Array.isArray(images) || !images.every(encoded) || !Array.isArray(files) ||
      !files.every(file => typeof file?.name === "string" && encoded(file.data)) || (topic !== undefined && typeof topic !== "string") ||
      (quote !== undefined && !(typeof quote?.id === "string" && (quote.from === "dou" || quote.from === "user")))) {
      throw new Error("send { text, images?, files?: [{ name, data }], topic?, quote?: { id, from } }");
    }
    return routes.message(text, images.map(image => Buffer.from(image, "base64")),
      files.map(({ name, data }) => ({ name, data: Buffer.from(data, "base64") })), topic, quote);
  }
  if (task?.[2] === "answer") {
    const { text } = await body() ?? {};
    if (typeof text !== "string") throw new Error("send { text }");
    return routes.answer(Number(task[1]), text);
  }
  if (tick) {
    const { due } = await body() ?? {};
    if (typeof due !== "number") throw new Error("send { due }");
    return routes.tick(tick[1]!, due, tick[2] === "tick");
  }
  if (runs) return routes.runs(runs[1]!);
  if (task) return routes[task[2] as "stop" | "undo" | "retry"](Number(task[1]));
  if (job) return routes.job(job[1]!, job[2] as "pause" | "resume" | "delete" | "run");
  throw new NotFound();
}

// Listens on `address` (host:port) for the apps, and when `relay` is set, reaches them through it too (docs/relay.md). Every
// request carries a bearer token: an app on the same machine reads its own from <state>/app.json, and another device is
// given one when it is paired (devices.ts).
export async function openApps(address: string, relay: string | undefined, lan: string | undefined, state: string,
  routes: Routes, fatal: (error: unknown) => void) {
  const [, host, port] = /^(.+):(\d+)$/u.exec(address) ?? [];
  if (!host) throw new Error("DOU_HTTP must be host:port");
  const file = join(state, "app.json");
  const saved = await readFile(file, "utf8").then(text => String(JSON.parse(text).token), (error: NodeJS.ErrnoException) => {
    // Another token would shut out everyone who has this one.
    if (error.code !== "ENOENT") throw error;
    return "";
  });
  const token = /^[0-9a-f]{48}$/u.test(saved) ? saved : randomBytes(24).toString("hex");
  const listeners = new Set<Listener>();
  const devices = new Devices(state, token, () => { for (const listener of listeners) listener("devices", { devices: devices.list() }); });
  // The pairing link carries a token and Dou's key: an app shows it as a QR code for the next device to scan.
  const link = () => linked ? `dou://pair?${new URLSearchParams({ relay: relay!, id: linked.id, key: linked.key, ...lan ? { lan } : {}, token: devices.pair })}` : null;
  const listen = (listener: Listener, stream: Parameters<Devices["join"]>[0]) => {
    const leave = devices.join(stream);
    listeners.add(listener);
    return () => {
      listeners.delete(listener);
      leave();
    };
  };
  const reply = (response: ServerResponse, status: number, value: unknown) => {
    response.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
    response.end(JSON.stringify(value));
  };
  const failed = (error: unknown) => {
    if (error instanceof StateError) fatal(error);
    if (error instanceof Removed) return { status: 401, body: { error: "unauthorized" } };
    if (error instanceof PrimaryMacOnly) return { status: 403, body: { error: error.message } };
    if (error instanceof NotFound || (error as NodeJS.ErrnoException)?.code === "ENOENT") {
      return { status: 404, body: { error: "找不到了，可能已经改名或删掉" } };
    }
    // Apps show this text to Max as is; an internal English message would mean nothing to him.
    const message = errorMessage(error);
    if (/\p{Script=Han}/u.test(message)) return { status: 400, body: { error: message } };
    console.error("Dou app request failed:", message);
    return { status: 400, body: { error: "Dou 没能做到这件事" } };
  };

  async function handle(request: IncomingMessage, response: ServerResponse) {
    const header = request.headers.authorization;
    const peer = request.socket.remoteAddress?.replace(/^::ffff:/u, "");
    const local = peer === "::1" || peer?.startsWith("127.") === true;
    const who = () => devices.identify(header?.startsWith("Bearer ") ? header.slice(7) : undefined, local);
    const device = who();
    if (device === undefined) return reply(response, 401, { error: "unauthorized" });
    if (request.method === "GET" && request.url?.split("?")[0] === "/v1/events") {
      response.writeHead(200, { "Content-Type": "text/event-stream", "Cache-Control": "no-store" });
      response.write(": dou\n\n");
      const listener: Listener = (type, data) => {
        if (response.writableLength > 1 << 20) response.destroy();
        else response.write(type ? `event: ${type}\ndata: ${JSON.stringify(data)}\n\n` : ": \n\n");
      };
      response.on("close", listen(listener, { device, relayed: false, end: () => response.destroy() }));
      return;
    }
    // It may have been removed while its words were on their way.
    const sent = async () => {
      const sent = await body(request);
      if (who() !== device) throw new Removed();
      return sent;
    };
    try {
      reply(response, 200, await answer(routes, request.method ?? "", request.url ?? "/", sent, { device, local, devices, link }));
    } catch (error) {
      if (response.headersSent) return response.destroy();
      const { status, body } = failed(error);
      reply(response, status, body);
    }
  }

  const server = createServer((request, response) => void handle(request, response));
  server.listen(Number(port), host);
  await once(server, "listening");
  const local = host === "0.0.0.0" || host === "::" ? "127.0.0.1" : host;
  const linked = relay ? await openRelay(relay, state, {
    async call({ method, path, token, body }) {
      const device = devices.identify(token);
      if (device === undefined) return { status: 401, body: { error: "unauthorized" } };
      return answer(routes, method, path, async () => body, { device, local: false, devices, link }).then(body => ({ status: 200, body }), failed);
    },
    listen(token, listener, end) {
      const device = devices.identify(token);
      return device === undefined ? undefined : listen(listener, { device, relayed: true, end });
    },
  }) : undefined;
  writeWhole(file, JSON.stringify({ address: `http://${local}:${port}`, token }));
  // A comment now and then keeps proxies and the phone's network from closing a quiet stream.
  const alive = setInterval(() => { for (const listener of listeners) listener("", null); }, 25_000);
  return {
    publish(type: "item" | "history-item" | "remove" | "text" | "schedule" | "topics" | "unread", data: unknown) {
      for (const listener of listeners) listener(type, data);
    },
    close() {
      clearInterval(alive);
      linked?.close();
      listeners.clear();
      server.close();
      server.closeAllConnections();
    },
  };
}
