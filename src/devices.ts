import { createHash, randomBytes, randomUUID } from "node:crypto";
import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

// The devices Max reaches Dou from (docs/apps.md), each with a token of its own, so one can be removed and the rest go on.

const kinds = ["laptop", "desktop", "phone"] as const;
type About = { name: string; kind: typeof kinds[number]; version: string };
// `install` is the device's own mark, so pairing it again takes its old place. Only a token's hash is kept.
type Device = About & { id: string; install: string; token: string; seenAt: number; usedAt: number };
type Saved = {
  // What the pairing link carries.
  pair: string;
  // Once a device has been removed, the token every device shared before 2026-12-26 opens nothing from outside this Mac.
  closed: boolean;
  devices: Device[];
};

// The Mac Dou runs on; it reads its token from app.json. "" is a caller let in without being one of the devices: an app
// that has just been given the pairing link, or one from before devices had tokens of their own.
export const home = "home";

export type Stream = { device: string; relayed: boolean; end(): void };

const hash = (token: string) => createHash("sha256").update(token).digest("hex");
const text = (value: unknown, max: number): value is string => typeof value === "string" && value.trim() !== "" && value.length <= max;

export class Devices {
  readonly #file: string;
  readonly #homeToken: string;
  readonly #changed: () => void;
  readonly #saved: Saved;
  readonly #streams = new Set<Stream>();
  // Phones put away. iOS stops an app without closing its connection, so an open stream does not say one is there.
  readonly #resting = new Set<string>();

  constructor(state: string, homeToken: string, changed: () => void) {
    this.#file = join(state, "devices.json");
    this.#homeToken = hash(homeToken);
    this.#changed = changed;
    this.#saved = existsSync(this.#file) ? JSON.parse(readFileSync(this.#file, "utf8")) as Saved : {
      pair: randomBytes(24).toString("hex"),
      closed: false,
      devices: [{ id: home, install: "", token: "", name: "Mac", kind: "desktop", version: "", seenAt: 0, usedAt: 0 }],
    };
    this.#save();
  }

  get pair() { return this.#saved.pair; }

  // Who holds this token, or undefined when nobody may.
  identify(token = "", local = false): string | undefined {
    const given = hash(token);
    if (given === this.#homeToken) return local ? home : this.#saved.closed ? undefined : "";
    if (given === hash(this.#saved.pair)) return "";
    return this.#saved.devices.find(device => device.token === given)?.id;
  }

  // A device says what it is. One that has no token of its own yet is given it here, once.
  introduce(caller: string, about: Record<string, unknown>): { id: string; token?: string } {
    const { install, name, kind, version } = about;
    if (!text(install, 64) || !text(name, 64) || !text(version, 32) || !kinds.includes(kind as About["kind"])) {
      throw new Error("send { install, name, kind: 'laptop' | 'desktop' | 'phone', version, home? }");
    }
    const told = { install, name, kind: kind as About["kind"], version };
    const known = this.#find(caller === home && about.home !== true ? "" : caller);
    if (known) {
      Object.assign(known, told);
      this.#commit();
      return { id: known.id };
    }
    const token = randomBytes(24).toString("hex");
    const before = this.#saved.devices.find(device => device.id !== home && device.install === install);
    const device = { id: before?.id ?? randomUUID(), ...told, token: hash(token), seenAt: Date.now(), usedAt: before?.usedAt ?? 0 };
    this.#saved.devices = [...this.#saved.devices.filter(other => other !== before), device];
    this.#commit();
    return { id: device.id, token };
  }

  // Forgets a device for good: its token, the link it may have been paired with, and what it has open.
  remove(id: string) {
    if (id === home || !this.#find(id)) return false;
    this.#saved.devices = this.#saved.devices.filter(device => device.id !== id);
    this.#saved.pair = randomBytes(24).toString("hex");
    this.#saved.closed = true;
    this.#commit();
    // After the answer, which a device that removes itself waits for on the same connection. A caller without a token of
    // its own came by what no longer opens anything.
    setImmediate(() => { for (const stream of [...this.#streams]) if (stream.device === id || !stream.device) stream.end(); });
    return true;
  }

  join(stream: Stream) {
    this.#streams.add(stream);
    this.#resting.delete(stream.device);
    this.#seen(stream.device);
    return () => { if (this.#streams.delete(stream)) this.#seen(stream.device); };
  }

  // Max has this device in hand, or has just put it away.
  hold(id: string, held: boolean) {
    const device = this.#find(id);
    if (!device) return;
    device.seenAt = Date.now();
    if (held) device.usedAt = device.seenAt;
    this.#resting[held ? "delete" : "add"](id);
    this.#commit();
  }

  list() {
    const devices = this.#saved.devices.map(({ id, name, kind, version, seenAt, usedAt }) => {
      const streams = [...this.#streams].filter(stream => stream.device === id);
      const connected = id === home || (streams.length > 0 && !this.#resting.has(id));
      return { id, name, kind, version, seenAt, usedAt, connected, relayed: connected && streams.length > 0 && streams.every(stream => stream.relayed) };
    });
    const last = Math.max(...devices.filter(device => device.connected).map(device => device.usedAt));
    return devices.map(({ usedAt, ...device }) => ({ ...device, inUse: device.connected && usedAt > 0 && usedAt === last }));
  }

  #find(id: string) { return this.#saved.devices.find(device => device.id === id); }

  #seen(id: string) {
    const device = this.#find(id);
    if (!device) return;
    if (!this.#resting.has(id)) device.seenAt = Date.now();
    this.#commit();
  }

  #commit() {
    this.#save();
    this.#changed();
  }

  #save() {
    const next = `${this.#file}.tmp`;
    writeFileSync(next, JSON.stringify(this.#saved, null, 2) + "\n", { mode: 0o600 });
    renameSync(next, this.#file);
  }
}
