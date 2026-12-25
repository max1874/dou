import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { chmod, unlink } from "node:fs/promises";
import { createServer } from "node:net";
import type { Server } from "node:net";
import { join } from "node:path";
import { errorMessage } from "./harness.ts";

const actions = ["cite", "recall", "stop", "ask", "say", "answer", "schedule", "digest", "review", "delegate", "keep", "plugin"] as const;
export type BridgeAction = typeof actions[number];

export type BridgeHandler = (action: BridgeAction, args: Record<string, unknown>) => Promise<unknown> | unknown;

const maxLineBytes = 128 << 10;

// Private Unix domain socket bridge inside `<state>/bridge.sock` (mode 0600).
// Every execution harness (`dou-sdk`, `claude-sdk`, `codex-sdk`) talks to Dou Core identically via `bin/dou-tool`
// authenticated by an ephemeral per-task token that is unregistered as soon as the task finishes.
export class Bridge {
  readonly socketPath: string;
  readonly #server: Server;
  readonly #handlers: Map<string, BridgeHandler>;

  private constructor(socketPath: string, server: Server, handlers: Map<string, BridgeHandler>) {
    this.socketPath = socketPath;
    this.#server = server;
    this.#handlers = handlers;
  }

  static async open(stateDir: string): Promise<Bridge> {
    const socketPath = join(stateDir, "bridge.sock");
    await unlink(socketPath).catch(() => {});
    const handlers = new Map<string, BridgeHandler>();
    const server = createServer(socket => {
      let buffer = "";
      socket.setEncoding("utf8");
      socket.on("error", () => {});
      socket.on("data", chunk => {
        buffer += chunk;
        if (Buffer.byteLength(buffer) > maxLineBytes) {
          socket.end(JSON.stringify({ ok: false, error: "bridge request too large" }) + "\n");
          return;
        }
        const newline = buffer.indexOf("\n");
        if (newline < 0) return;
        const line = buffer.slice(0, newline);
        buffer = "";
        void (async () => {
          try {
            const parsed = JSON.parse(line) as { token?: unknown; action?: unknown; args?: unknown };
            if (typeof parsed.token !== "string" || typeof parsed.action !== "string") {
              throw new Error("invalid bridge request");
            }
            const handler = handlers.get(parsed.token);
            if (!handler) throw new Error("invalid or expired task token");
            if (!(actions as readonly string[]).includes(parsed.action)) {
              throw new Error(`unknown action: ${parsed.action}`);
            }
            const args = parsed.args && typeof parsed.args === "object" ? parsed.args as Record<string, unknown> : {};
            const data = await handler(parsed.action as BridgeAction, args);
            socket.end(JSON.stringify({ ok: true, data }) + "\n");
          } catch (error) {
            socket.end(JSON.stringify({ ok: false, error: errorMessage(error) }) + "\n");
          }
        })();
      });
    });
    server.listen(socketPath);
    await once(server, "listening");
    await chmod(socketPath, 0o600).catch(() => {});
    return new Bridge(socketPath, server, handlers);
  }

  register(handler: BridgeHandler): { token: string; dispose: () => void } {
    const token = randomBytes(24).toString("hex");
    this.#handlers.set(token, handler);
    return { token, dispose: () => { this.#handlers.delete(token); } };
  }

  close() {
    this.#server.close();
    void unlink(this.socketPath).catch(() => {});
  }
}
