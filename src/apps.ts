import { randomBytes, timingSafeEqual } from "node:crypto";
import { once } from "node:events";
import { readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import type { IncomingMessage, ServerResponse } from "node:http";
import { join } from "node:path";
import { errorMessage } from "./model.ts";
import { StateError } from "./state.ts";

// What the macOS and iPhone apps may ask of the service (docs/apps.md). Each answers JSON; an Error is the app's to show.
export type Routes = {
  snapshot(): unknown;
  message(text: string): Promise<unknown>;
  stop(task: number): unknown;
  background(task: number): unknown;
  undo(task: number): Promise<unknown>;
  job(key: string, action: "pause" | "resume" | "delete" | "run"): Promise<unknown>;
  schedule(): Promise<unknown>;
  note(path: string): Promise<unknown>;
};

const maxBody = 64 << 10;

async function body(request: IncomingMessage) {
  let raw = "";
  for await (const chunk of request) {
    raw += chunk;
    if (raw.length > maxBody) throw new Error("message is too large");
  }
  const value = JSON.parse(raw || "{}") as { text?: unknown };
  if (typeof value.text !== "string") throw new Error("send { text }");
  return value.text;
}

// Listens on `address` (host:port) for the apps. Every request carries the bearer token kept in <state>/app.json, which an
// app on the same machine reads and the iPhone is given once. Events reach every open /v1/events stream.
export async function openApps(address: string, state: string, routes: Routes, fatal: (error: unknown) => void) {
  const [, host, port] = /^(.+):(\d+)$/u.exec(address) ?? [];
  if (!host) throw new Error("DOU_HTTP must be host:port");
  const file = join(state, "app.json");
  const saved = await readFile(file, "utf8").then(text => String(JSON.parse(text).token), () => "");
  const token = /^[0-9a-f]{48}$/u.test(saved) ? saved : randomBytes(24).toString("hex");
  const expected = Buffer.from("Bearer " + token);
  const streams = new Set<ServerResponse>();
  const reply = (response: ServerResponse, status: number, value: unknown) => {
    response.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
    response.end(JSON.stringify(value));
  };

  async function handle(request: IncomingMessage, response: ServerResponse) {
    const given = Buffer.from(request.headers.authorization ?? "");
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) return reply(response, 401, { error: "unauthorized" });
    const { pathname, searchParams } = new URL(request.url ?? "/", "http://dou");
    const route = `${request.method} ${pathname}`;
    const task = /^POST \/v1\/tasks\/(\d+)\/(stop|background|undo)$/u.exec(route);
    const job = /^POST \/v1\/jobs\/([0-9a-f]{24})\/(pause|resume|delete|run)$/u.exec(route);
    if (route === "GET /v1/snapshot") return reply(response, 200, routes.snapshot());
    if (route === "GET /v1/schedule") return reply(response, 200, await routes.schedule());
    if (route === "GET /v1/note") return reply(response, 200, await routes.note(searchParams.get("path") ?? ""));
    if (route === "POST /v1/messages") return reply(response, 200, await routes.message(await body(request)));
    if (task) return reply(response, 200, await routes[task[2] as "stop" | "background" | "undo"](Number(task[1])));
    if (job) return reply(response, 200, await routes.job(job[1]!, job[2] as "pause" | "resume" | "delete" | "run"));
    if (route !== "GET /v1/events") return reply(response, 404, { error: "not found" });
    response.writeHead(200, { "Content-Type": "text/event-stream", "Cache-Control": "no-store" });
    response.write(": dou\n\n");
    streams.add(response);
    response.on("close", () => streams.delete(response));
  }

  const server = createServer((request, response) => void handle(request, response).catch(error => {
    if (error instanceof StateError) fatal(error);
    if (!response.headersSent) reply(response, 400, { error: errorMessage(error) });
    else response.destroy();
  }));
  server.listen(Number(port), host);
  await once(server, "listening");
  const local = host === "0.0.0.0" || host === "::" ? "127.0.0.1" : host;
  await writeFile(file, JSON.stringify({ address: `http://${local}:${port}`, token }), { mode: 0o600 });
  const write = (text: string) => {
    for (const stream of streams) {
      if (stream.writableLength > 1 << 20) stream.destroy();
      else stream.write(text);
    }
  };
  // A comment now and then keeps proxies and the phone's network from closing a quiet stream.
  const alive = setInterval(() => write(": \n\n"), 25_000);
  return {
    publish(type: "item" | "text" | "schedule", data: unknown) {
      write(`event: ${type}\ndata: ${JSON.stringify(data)}\n\n`);
    },
    close() {
      clearInterval(alive);
      for (const stream of streams) stream.end();
      server.close();
      server.closeAllConnections();
    },
  };
}
