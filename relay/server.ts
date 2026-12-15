import { createHash, createPublicKey, randomBytes, verify } from "node:crypto";
import { createServer } from "node:http";
import { WebSocket, WebSocketServer } from "ws";

// The relay between Max's Dou and his phones (docs/relay.md): a pipe for frames it cannot read. Dou proves its ID by signing a
// challenge; each phone connection becomes a numbered channel of that Dou's socket. Nothing is stored.

const port = Number(process.env.PORT ?? 8787);
const maxPhones = 8, maxPerAddress = 20, beat = 25_000, maxQueued = 64 << 20;
const close = Buffer.of(0xff);

type Dou = { socket: WebSocket; phones: Map<number, WebSocket> };
const dous = new Map<string, Dou>();
const perAddress = new Map<string, number>();
const alive = new WeakSet<WebSocket>();
let nextChannel = 0;

const ed25519 = (key: Buffer) => createPublicKey({ key: { kty: "OKP", crv: "Ed25519", x: key.toString("base64url") }, format: "jwk" });
const channelFrame = (channel: number, payload: Buffer) => {
  const head = Buffer.alloc(4);
  head.writeUInt32BE(channel);
  return Buffer.concat([head, payload]);
};

function serveDou(socket: WebSocket, id: string) {
  const challenge = randomBytes(32);
  socket.send(challenge);
  socket.once("message", (answer: Buffer) => {
    const key = answer.subarray(0, 32);
    const proven = answer.length === 96 && createHash("sha256").update(key).digest().subarray(0, 16).toString("hex") === id &&
      verify(null, challenge, ed25519(key), answer.subarray(32));
    if (!proven) return socket.close(4001, "not this Dou");
    // A Dou that reconnects replaces its old socket, whose phones then reconnect.
    dous.get(id)?.socket.close(4009, "replaced");
    const dou: Dou = { socket, phones: new Map() };
    dous.set(id, dou);
    console.log("dou connected", id);
    socket.on("message", (frame: Buffer) => {
      if (frame.length < 5) return;
      const phone = dou.phones.get(frame.readUInt32BE(0));
      const payload = frame.subarray(4);
      if (phone && payload.equals(close)) phone.close(4000, "closed by Dou");
      else if (phone?.readyState === WebSocket.OPEN) phone.send(payload);
    });
    socket.on("close", () => {
      if (dous.get(id) === dou) dous.delete(id);
      for (const phone of dou.phones.values()) phone.close(4004, "Dou left");
      console.log("dou left", id);
    });
  });
}

function servePhone(socket: WebSocket, id: string) {
  const dou = dous.get(id);
  if (!dou || dou.phones.size >= maxPhones) return socket.close(4004, "Dou is not here");
  const channel = nextChannel = (nextChannel + 1) >>> 0;
  dou.phones.set(channel, socket);
  socket.on("message", (payload: Buffer) => {
    if (!payload.length || dou.socket.readyState !== WebSocket.OPEN) return;
    // A phone that sends faster than Dou reads is cut off rather than queued without end.
    if (dou.socket.bufferedAmount > maxQueued) return socket.close(4008, "too fast");
    dou.socket.send(channelFrame(channel, payload));
  });
  socket.on("close", () => {
    dou.phones.delete(channel);
    if (dou.socket.readyState === WebSocket.OPEN) dou.socket.send(channelFrame(channel, close));
  });
}

// A snapshot is one frame and grows with the conversation; 16 MiB leaves it room.
const sockets = new WebSocketServer({ noServer: true, maxPayload: 16 << 20 });
const server = createServer((_, response) => response.writeHead(404).end());
server.on("upgrade", (request, stream, head) => {
  const route = /^\/(dou|phone)\/([0-9a-f]{32})$/u.exec(request.url ?? "");
  // Caddy, the only way in, names the caller in X-Forwarded-For.
  const address = String(request.headers["x-forwarded-for"] ?? request.socket.remoteAddress).split(",")[0]!.trim();
  const count = perAddress.get(address) ?? 0;
  if (!route || count >= maxPerAddress) return stream.destroy();
  sockets.handleUpgrade(request, stream, head, socket => {
    perAddress.set(address, count + 1);
    socket.on("close", () => {
      const left = (perAddress.get(address) ?? 1) - 1;
      if (left) perAddress.set(address, left);
      else perAddress.delete(address);
    });
    alive.add(socket);
    socket.on("pong", () => alive.add(socket));
    // Bytes arriving are a live socket too: a pong queues behind the frame being uploaded, so eight photos over a slow
    // uplink took longer than a beat and the message was cut off (2026-12-15).
    stream.on("data", () => alive.add(socket));
    socket.on("error", () => socket.terminate());
    if (route[1] === "dou") serveDou(socket, route[2]!);
    else servePhone(socket, route[2]!);
  });
});

// Every 25 s each socket is pinged, and sent an empty frame its side can watch for; one that sent nothing since, not even
// the pong, is gone.
setInterval(() => {
  for (const socket of sockets.clients) {
    if (!alive.delete(socket)) {
      socket.terminate();
      continue;
    }
    socket.ping();
    socket.send(Buffer.alloc(0));
  }
}, beat);

server.listen(port, () => console.log("relay listening on", port));
