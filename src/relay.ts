import { createCipheriv, createDecipheriv, createHash, createPrivateKey, createPublicKey, diffieHellman, generateKeyPairSync, hkdfSync,
  sign } from "node:crypto";
import type { KeyObject } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import type { Call, Listener } from "./apps.ts";

// Dou's side of the relay (docs/relay.md): it connects out to the relay, proves its ID, and serves each phone that reaches it
// there over an end-to-end encrypted channel the relay cannot read.

type Interface = {
  call(call: Call): Promise<{ status: number; body: unknown }>;
  // Undefined when the token opens nothing; `end` drops the phone when it no longer does.
  listen(token: string | undefined, listener: Listener, end: () => void): (() => void) | undefined;
};

const salt = Buffer.from("dou-relay-1");
const close = 0xff;
const silence = 70_000;

async function loadKeys(state: string) {
  const file = join(state, "relay.json");
  const saved = await readFile(file, "utf8").then(text => JSON.parse(text) as Record<"identity" | "exchange", object>, () => undefined);
  if (saved) {
    return { identity: createPrivateKey({ key: saved.identity, format: "jwk" }), exchange: createPrivateKey({ key: saved.exchange, format: "jwk" }) };
  }
  const identity = generateKeyPairSync("ed25519").privateKey, exchange = generateKeyPairSync("x25519").privateKey;
  await writeFile(file, JSON.stringify({ identity: identity.export({ format: "jwk" }), exchange: exchange.export({ format: "jwk" }) }), { mode: 0o600 });
  return { identity, exchange };
}

const raw = (key: KeyObject) => Buffer.from(createPublicKey(key).export({ format: "jwk" }).x!, "base64url");
const x25519 = (bytes: Buffer) => createPublicKey({ key: { kty: "OKP", crv: "X25519", x: bytes.toString("base64url") }, format: "jwk" });
const nonce = (counter: bigint) => {
  const bytes = Buffer.alloc(12);
  bytes.writeBigUInt64BE(counter, 4);
  return bytes;
};

// One phone's channel: the handshake, then encrypted JSON both ways.
class Channel {
  #keys?: { in: Buffer; out: Buffer; received: bigint; sent: bigint };
  #stops: (() => void)[] = [];
  readonly exchange: KeyObject;
  readonly frame: (payload: Buffer) => void;
  readonly api: Interface;
  readonly drop: () => void;

  constructor(exchange: KeyObject, frame: (payload: Buffer) => void, api: Interface, drop: () => void) {
    this.exchange = exchange;
    this.frame = frame;
    this.api = api;
    this.drop = drop;
  }

  // Returns false when the frame does not open, and the channel must close.
  receive(payload: Buffer) {
    if (!this.#keys) return this.#hello(payload);
    let text: string;
    try {
      const decipher = createDecipheriv("chacha20-poly1305", this.#keys.in, nonce(this.#keys.received++), { authTagLength: 16 });
      decipher.setAuthTag(payload.subarray(-16));
      text = Buffer.concat([decipher.update(payload.subarray(0, -16)), decipher.final()]).toString();
    } catch {
      return false;
    }
    void this.#serve(JSON.parse(text) as Call & { id: number }).catch(error => console.error("Dou relay: a request failed:", error));
    return true;
  }

  // The phone's fresh key, answered with Dou's own, so a recorded session replayed by the relay derives other keys.
  #hello(theirs: Buffer) {
    if (theirs.length !== 32) return false;
    const mine = generateKeyPairSync("x25519").privateKey;
    const phone = x25519(theirs);
    const secret = Buffer.concat([diffieHellman({ privateKey: this.exchange, publicKey: phone }), diffieHellman({ privateKey: mine, publicKey: phone })]);
    const keys = Buffer.from(hkdfSync("sha256", secret, salt, Buffer.alloc(0), 64));
    this.#keys = { in: keys.subarray(0, 32), out: keys.subarray(32), received: 0n, sent: 0n };
    this.frame(raw(mine));
    return true;
  }

  #send(message: object) {
    const keys = this.#keys!;
    const cipher = createCipheriv("chacha20-poly1305", keys.out, nonce(keys.sent++), { authTagLength: 16 });
    this.frame(Buffer.concat([cipher.update(JSON.stringify(message)), cipher.final(), cipher.getAuthTag()]));
  }

  async #serve({ id, ...call }: Call & { id: number }) {
    if (call.method !== "GET" || call.path !== "/v1/events") return this.#send({ id, ...await this.api.call(call) });
    // The stream answers like any request, then carries events until the channel closes.
    const stop = this.api.listen(call.token, (event, data) => { if (event) this.#send({ id, event, data }); }, this.drop);
    if (!stop) return this.#send({ id, status: 401, body: { error: "unauthorized" } });
    this.#stops.push(stop);
    this.#send({ id, status: 200 });
  }

  end() {
    for (const stop of this.#stops) stop();
  }
}

// Connects to the relay at `url` and keeps connecting; returns Dou's relay ID and the key phones encrypt to.
export async function openRelay(url: string, state: string, api: Interface) {
  const { identity, exchange } = await loadKeys(state);
  const id = createHash("sha256").update(raw(identity)).digest().subarray(0, 16).toString("hex");
  let socket: WebSocket | undefined;
  let closed = false;
  let wait = 1_000;

  const connect = () => {
    const channels = new Map<number, Channel>();
    const ws = socket = new WebSocket(`${url.replace(/\/+$/u, "")}/dou/${id}`);
    ws.binaryType = "arraybuffer";
    let registered = false, heard = Date.now();
    const watch = setInterval(() => { if (Date.now() - heard > silence) ws.close(); }, 10_000);
    const frame = (channel: number, payload: Buffer) => {
      if (ws.readyState !== WebSocket.OPEN) return;
      // A phone that cannot keep up is not worth holding everything for; dropping the connection resets every channel. The
      // limit is several whole frames (16 MiB each), so one large answer is not mistaken for a stuck phone.
      if (ws.bufferedAmount > 64 << 20) return ws.close();
      const head = Buffer.alloc(4);
      head.writeUInt32BE(channel);
      ws.send(Buffer.concat([head, payload]));
    };
    ws.addEventListener("message", ({ data }) => {
      heard = Date.now();
      const bytes = Buffer.from(data as ArrayBuffer);
      if (!registered) {
        // The relay's challenge, signed to prove this socket holds Dou's identity.
        ws.send(Buffer.concat([raw(identity), sign(null, bytes, identity)]));
        registered = true;
        wait = 1_000;
        console.error("Dou relay: connected as", id);
        return;
      }
      if (bytes.length < 5) return;
      const number = bytes.readUInt32BE(0), payload = bytes.subarray(4);
      if (payload.length === 1 && payload[0] === close) {
        channels.get(number)?.end();
        channels.delete(number);
        return;
      }
      let channel = channels.get(number);
      const drop = () => {
        channels.get(number)?.end();
        channels.delete(number);
        frame(number, Buffer.of(close));
      };
      if (!channel) channels.set(number, channel = new Channel(exchange, payload => frame(number, payload), api, drop));
      if (!channel.receive(payload)) drop();
    });
    ws.addEventListener("close", () => {
      clearInterval(watch);
      for (const channel of channels.values()) channel.end();
      if (closed) return;
      if (registered) console.error("Dou relay: disconnected; reconnecting");
      setTimeout(connect, wait);
      wait = Math.min(wait * 2, 60_000);
    });
  };
  connect();
  return {
    id,
    key: raw(exchange).toString("base64url"),
    close() {
      closed = true;
      socket?.close();
    },
  };
}
