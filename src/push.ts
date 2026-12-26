import { createPrivateKey, randomUUID, sign } from "node:crypto";
import type { KeyObject } from "node:crypto";
import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { connect } from "node:http2";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { errorMessage } from "./harness.ts";

export type PushEnv = "production" | "sandbox";
// `device` is whose it is (devices.ts), so a removed one hears nothing more.
type Device = { token: string; env: PushEnv; updatedAt: number; device?: string };
type Stored = { devices: Device[] };

export type PushConfig = {
  keyId?: string;
  teamId?: string;
  keyP8?: string;
  keyFile?: string;
  topic?: string;
  // Optional override (e.g. a local HTTP/2 endpoint for verification).
  hosts?: Record<PushEnv, string>;
};

const tokenPattern = /^[0-9a-f]{64,200}$/iu;
const maxDevices = 16;
const badgeSettleMs = 3000;
// A dropped connection is tried again soon, then every minute, for an hour.
const retrySoonMs = 5000;
const retrySoon = 12;
const retryMs = 60_000;
const giveUpMs = 3600_000;
const jwtLifetimeMs = 45 * 60_000;
const defaultTopic = "com.max1874.dou";
const defaultHosts: Record<PushEnv, string> = {
  production: "https://api.push.apple.com",
  sandbox: "https://api.sandbox.push.apple.com",
};

function parsePrivateKey(raw?: string, file?: string): KeyObject | undefined {
  const source = raw?.trim() || (file && existsSync(file) ? readFileSync(file, "utf8").trim() : "");
  if (!source) return undefined;
  let pem = source.replace(/\\n/gu, "\n");
  if (!pem.includes("BEGIN PRIVATE KEY")) {
    const decoded = Buffer.from(pem.replace(/\s+/gu, ""), "base64").toString("utf8");
    if (decoded.includes("BEGIN PRIVATE KEY")) {
      pem = decoded;
    } else {
      const body = pem.replace(/\s+/gu, "").match(/.{1,64}/gu)?.join("\n") ?? pem;
      pem = `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`;
    }
  }
  return createPrivateKey(pem);
}

function base64url(input: Buffer | string) {
  return Buffer.from(input).toString("base64url");
}

function clipBody(text: string, max = 140) {
  const oneLine = text.replace(/\s+/gu, " ").trim();
  return oneLine.length > max ? oneLine.slice(0, max) + "…" : oneLine;
}

/**
 * Direct Apple Push Notification service (APNs) sender over HTTP/2.
 * Runs inside Dou Core so the relay remains a blind end-to-end encrypted pipe and never sees message text or Apple keys.
 */
export class Push {
  readonly #file: string;
  readonly #keyId: string;
  readonly #teamId: string;
  readonly #topic: string;
  readonly #key?: KeyObject;
  readonly #hosts: Record<PushEnv, string>;
  #devices: Device[] = [];
  #jwt?: { token: string; issuedAt: number };
  // The number on the phones' icon: what it should be, what each was last told, and which are being told.
  #badge = 0;
  readonly #badgeSent = new Map<string, number>();
  #settling?: NodeJS.Timeout;
  readonly #badging = new Set<string>();

  constructor(stateDir: string, config: PushConfig = {}) {
    this.#file = join(stateDir, "push.json");
    this.#keyId = (config.keyId ?? "").trim();
    this.#teamId = (config.teamId ?? "").trim();
    this.#topic = (config.topic ?? defaultTopic).trim() || defaultTopic;
    this.#hosts = config.hosts ?? defaultHosts;
    try {
      this.#key = parsePrivateKey(config.keyP8, config.keyFile);
    } catch (error) {
      console.error("Dou APNs key could not be loaded:", errorMessage(error));
    }
    this.#load();
  }

  get configured(): boolean {
    return Boolean(this.#key && this.#keyId && this.#teamId);
  }

  devices(): readonly Device[] {
    return this.#devices.slice();
  }

  register(rawToken: string, rawEnv?: string, device?: string): { ok: true; configured: boolean } {
    const token = rawToken.trim().toLowerCase();
    if (!tokenPattern.test(token)) throw new Error("推送令牌格式不对");
    const env: PushEnv = rawEnv === "sandbox" ? "sandbox" : "production";
    this.#devices = [
      ...this.#devices.filter(device => device.token !== token),
      { token, env, updatedAt: Date.now(), ...device ? { device } : {} },
    ].slice(-maxDevices);
    this.#save();
    return { ok: true, configured: this.configured };
  }

  // With it goes one that never said whose it is: the token it came with opens nothing any more either (devices.ts).
  forget(device: string) {
    this.#devices = this.#devices.filter(entry => entry.device && entry.device !== device);
    this.#save();
  }

  async notify(message: { title?: string; body: string; task?: number }) {
    const body = clipBody(message.body);
    if (!body) return;
    const aps = { alert: { title: message.title ?? "Dou", body }, sound: "default" };
    await Promise.all(this.#devices.map(device => this.#deliver(device, aps, message.task)));
  }

  /** Sets the number on the icon: with the next alert, or on its own once it has held, since what Max is looking at is read as it is said. */
  badge(count: number) {
    this.#badge = count;
    clearTimeout(this.#settling);
    this.#settling = setTimeout(() => {
      for (const device of this.#devices) {
        // One already on its way carries the count of the moment it gets through.
        if (this.#badging.has(device.token) || this.#badge === this.#badgeSent.get(device.token)) continue;
        this.#badging.add(device.token);
        void this.#deliver(device, {}).finally(() => this.#badging.delete(device.token));
      }
    }, badgeSettleMs).unref();
  }

  // Tried until Apple answers: from the Mac mini 14 of 20 connections were dropped before TLS (2026-12-23), and a reminder
  // reaches Max away from the Mac by nothing else. Should an answer be what was lost, the same collapse ID replaces the
  // first copy on the phone.
  async #deliver(device: Device, aps: object, task?: number) {
    if (!this.configured) return;
    const id = randomUUID();
    const began = Date.now();
    for (let attempt = 1; this.#devices.some(({ token }) => token === device.token); attempt++) {
      const badge = this.#badge;
      try {
        const { status, reason = "" } = await this.#send(device, JSON.stringify({ aps: { ...aps, badge }, ...(task !== undefined ? { task } : {}) }), id);
        if (!status || status === 429 || status >= 500) throw new Error(status ? `${status} ${reason}`.trim() : "closed without an answer");
        if (attempt > 1) console.error(`Dou APNs answered at attempt ${attempt} (${device.env})`);
        if (status === 200) {
          this.#badgeSent.set(device.token, badge);
          // It changed on the way, such as read on the Mac.
          if (this.#badge !== badge) this.badge(this.#badge);
        } else if (status === 410 || reason === "BadDeviceToken" || reason === "Unregistered") {
          this.#devices = this.#devices.filter(({ token }) => token !== device.token);
          this.#save();
        } else console.error(`Dou APNs delivery failed (${device.env}): ${status} ${reason}`.trim());
        return;
      } catch (error) {
        if (attempt === 1) console.error(`Dou APNs delivery error, trying again (${device.env}):`, errorMessage(error));
        if (Date.now() - began > giveUpMs) return console.error(`Dou APNs gave up after ${attempt} attempts (${device.env})`);
        await delay(attempt < retrySoon ? retrySoonMs : retryMs, undefined, { ref: false });
      }
    }
  }

  #token(): string {
    const now = Date.now();
    if (this.#jwt && now - this.#jwt.issuedAt < jwtLifetimeMs) return this.#jwt.token;
    const header = base64url(JSON.stringify({ alg: "ES256", kid: this.#keyId }));
    const claims = base64url(JSON.stringify({ iss: this.#teamId, iat: Math.floor(now / 1000) }));
    const unsigned = `${header}.${claims}`;
    const signature = sign("sha256", Buffer.from(unsigned), { key: this.#key!, dsaEncoding: "ieee-p1363" });
    const token = `${unsigned}.${signature.toString("base64url")}`;
    this.#jwt = { token, issuedAt: now };
    return token;
  }

  #send(device: Device, payload: string, id: string): Promise<{ status: number; reason?: string }> {
    return new Promise((resolve, reject) => {
      const host = this.#hosts[device.env];
      const client = connect(host, { rejectUnauthorized: !host.startsWith("http://") && !host.includes("127.0.0.1") });
      let settled = false;
      const done = (fn: () => void) => {
        if (settled) return;
        settled = true;
        client.close();
        fn();
      };
      client.on("error", error => done(() => reject(error)));
      const req = client.request({
        ":method": "POST",
        ":path": `/3/device/${device.token}`,
        authorization: `bearer ${this.#token()}`,
        "apns-topic": this.#topic,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-collapse-id": id,
        "content-type": "application/json",
      });
      req.setTimeout(10_000, () => {
        req.close();
        done(() => reject(new Error("APNs request timed out")));
      });
      let status = 0;
      const chunks: Buffer[] = [];
      req.on("response", headers => { status = Number(headers[":status"] ?? 0); });
      req.on("data", (chunk: Buffer) => chunks.push(chunk));
      req.on("error", error => done(() => reject(error)));
      req.on("end", () => {
        let reason: string | undefined;
        try {
          const parsed = JSON.parse(Buffer.concat(chunks).toString("utf8")) as { reason?: string };
          reason = parsed.reason;
        } catch {}
        done(() => resolve({ status, reason }));
      });
      req.end(payload);
    });
  }

  #load() {
    if (!existsSync(this.#file)) return;
    try {
      const parsed = JSON.parse(readFileSync(this.#file, "utf8")) as Partial<Stored>;
      if (Array.isArray(parsed.devices)) {
        this.#devices = parsed.devices.filter(
          (d): d is Device => typeof d?.token === "string" && tokenPattern.test(d.token) && (d.env === "production" || d.env === "sandbox"),
        ).slice(-maxDevices);
      }
    } catch (error) {
      console.error("Dou could not read push.json:", errorMessage(error));
    }
  }

  #save() {
    const tmp = `${this.#file}.tmp`;
    writeFileSync(tmp, JSON.stringify({ devices: this.#devices }, null, 2) + "\n", { mode: 0o600 });
    renameSync(tmp, this.#file);
  }
}
