import { chmod, mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { errorMessage } from "./harness.ts";

export type ConfigField = {
  type: "string" | "number" | "boolean" | "array" | "object";
  description?: string;
  required?: boolean;
  default?: unknown;
  secret?: boolean;
  items?: ConfigField;
  properties?: Record<string, ConfigField>;
};

export type ConfigSchema = {
  type: "object";
  properties: Record<string, ConfigField>;
};

export type PluginActionContext = {
  taskId: number;
  topic?: string;
  signal: AbortSignal;
  // Set only when the Core bound the owner's own yes or no to the proposal just shown (see matchReply).
  confirmedReply?: true;
  // Replaces the model's reply with `text`, shown exactly as written. A `version` makes it a proposal the owner can answer.
  present(text: string, version?: string): void;
  recordSideEffect(summary: string): void;
};

type ReplyAction = { action: string; args: Record<string, unknown> };
// Turns the owner's bare answer to the proposal `version`, the last thing said in that topic, into an action.
type ReplyMatcher = (text: string, version: string) => ReplyAction | undefined;
export type PluginReply = ReplyAction & { plugin: string };

export type PluginActionSpec = {
  description: string;
  usage: string;
  readonly?: boolean;
  execute(args: Record<string, unknown>, ctx: PluginActionContext): Promise<unknown> | unknown;
};

export type PluginRouteRequest = {
  method: string;
  path: string;
  query: URLSearchParams;
  body: () => Promise<unknown>;
  requireLocal(): void;
};

export type PluginRouteHandler = (req: PluginRouteRequest) => Promise<unknown> | unknown;
type ConfigUpdate = Record<string, unknown> | ((current: Record<string, unknown>) => Record<string, unknown>);

export type PluginContext = {
  readonly name: string;
  readonly dataDir: string;
  readonly workspace: string;
  // The running Core's channels. `notify` says `text` in a channel's conversation once per `key`, in the apps and on Feishu.
  readonly channels?: { stateDir: string; hasTopic(id: string): boolean; notify(topic: string, key: string, text: string): void };
  action(name: string, spec: PluginActionSpec): void;
  matchReply(match: ReplyMatcher): void;
  route(method: "GET" | "POST" | "DELETE", path: string, handler: PluginRouteHandler): void;
  effect(cleanup: () => Promise<void> | void): void;
  // Saves new settings and applies them by reloading the plugin, as when Max changes them on the plugins page.
  saveConfig(config: ConfigUpdate): Promise<void>;
};

// Thrown by a plugin's apply when its settings are wrong; the message is shown to Max on the plugins page as is.
export class PluginSetupError extends Error {}

export type DouPlugin<TConfig extends Record<string, unknown> = Record<string, unknown>> = {
  readonly name: string;
  // What the apps call the plugin, e.g. 邮件.
  readonly title: string;
  readonly description: string;
  readonly configSchema: ConfigSchema;
  readonly defaultEnabled?: boolean;
  readonly localConfigOnly?: boolean;
  apply(ctx: PluginContext, config: TConfig): Promise<void> | void;
};

export type PluginSummary = {
  name: string;
  title: string;
  description: string;
  enabled: boolean;
  status: "active" | "disabled" | "error";
  error: string;
  configSchema: ConfigSchema;
  config: Record<string, unknown>;
  actions: { name: string; usage: string; description: string; readonly: boolean }[];
};

type StoredPluginEntry = {
  enabled?: boolean;
  config?: Record<string, unknown>;
};

type StoredPluginsFile = {
  plugins: Record<string, StoredPluginEntry>;
};

type MountedPlugin = {
  plugin: DouPlugin;
  enabled: boolean;
  status: "active" | "disabled" | "error";
  error: string;
  config: Record<string, unknown>;
  actions: Map<string, PluginActionSpec>;
  matchReply?: ReplyMatcher;
  routes: Map<string, PluginRouteHandler>;
  cleanups: (() => Promise<void> | void)[];
};

const pluginNamePattern = /^[a-z][a-z0-9-]{0,31}$/u;

export function validateField(field: ConfigField, raw: unknown, path: string): unknown {
  const value = raw === undefined ? (field.default !== undefined ? structuredClone(field.default) : undefined) : raw;
  if (value === undefined) {
    if (field.required) throw new Error(`${path}: required`);
    return undefined;
  }
  if (field.type === "string") {
    if (typeof value !== "string") throw new Error(`${path}: expected string`);
    return value;
  }
  if (field.type === "number") {
    if (typeof value !== "number" || !Number.isFinite(value)) throw new Error(`${path}: expected number`);
    return value;
  }
  if (field.type === "boolean") {
    if (typeof value !== "boolean") throw new Error(`${path}: expected boolean`);
    return value;
  }
  if (field.type === "array") {
    if (!Array.isArray(value)) throw new Error(`${path}: expected array`);
    if (!field.items) return value;
    return value.map((item, idx) => validateField(field.items!, item, `${path}[${idx}]`));
  }
  if (field.type === "object") {
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error(`${path}: expected object`);
    const input = value as Record<string, unknown>;
    if (!field.properties) return { ...input };
    const out: Record<string, unknown> = {};
    for (const [key, propSchema] of Object.entries(field.properties)) {
      const parsed = validateField(propSchema, input[key], `${path}.${key}`);
      if (parsed !== undefined) out[key] = parsed;
    }
    return out;
  }
  return value;
}

export function validateConfig(schema: ConfigSchema, raw: unknown): Record<string, unknown> {
  return validateField(schema, raw ?? {}, "$") as Record<string, unknown>;
}

function redactField(field: ConfigField, value: unknown): unknown {
  if (value === undefined || value === null) return value;
  if (field.secret) return value ? "***" : "";
  if (field.type === "array" && Array.isArray(value) && field.items) {
    return value.map(item => redactField(field.items!, item));
  }
  if (field.type === "object" && typeof value === "object" && !Array.isArray(value) && field.properties) {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      const prop = field.properties[k];
      out[k] = prop ? redactField(prop, v) : v;
    }
    return out;
  }
  return value;
}

export function defaultPluginRoot(stateDir?: string): string {
  if (process.env.DOU_PLUGIN_DIR?.trim()) return process.env.DOU_PLUGIN_DIR.trim();
  // Keep isolated DOU_STATE_DIR test runs completely separate from the user's real ~/.config/dou/plugins.
  if (process.env.DOU_STATE_DIR?.trim() && stateDir) return join(stateDir, "plugins");
  return join(homedir(), ".config/dou/plugins");
}

async function readJsonFile<T>(file: string, fallback: T): Promise<T> {
  try {
    return JSON.parse(await readFile(file, "utf8")) as T;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return fallback;
    if (error instanceof SyntaxError) throw new Error("插件设置文件不是有效的 JSON。");
    throw error;
  }
}

async function writeAtomicJson(file: string, data: unknown): Promise<void> {
  await mkdir(dirname(file), { recursive: true, mode: 0o700 });
  await chmod(dirname(file), 0o700).catch(() => {});
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  await writeFile(tmp, JSON.stringify(data, null, 2) + "\n", { mode: 0o600 });
  await chmod(tmp, 0o600).catch(() => {});
  await rename(tmp, file);
}

// Minimal DSH-inspired plugin host: validates declarative config schemas, mounts plugins into Dou Core's
// CLI bridge and HTTP routes, and cleanly unwinds registered effects on reload or shutdown.
export class PluginHost {
  readonly root: string;
  readonly configFile: string;
  readonly #workspace: string;
  readonly #channels?: PluginContext["channels"];
  readonly #mounted = new Map<string, MountedPlugin>();
  #stored: StoredPluginsFile = { plugins: {} };
  #updating = Promise.resolve();

  constructor(root: string, workspace: string, channels?: PluginContext["channels"]) {
    this.root = root;
    this.configFile = join(root, "plugins.json");
    this.#workspace = workspace;
    this.#channels = channels;
  }

  register<T extends Record<string, unknown>>(plugin: DouPlugin<T>): void {
    if (!pluginNamePattern.test(plugin.name)) {
      throw new Error(`invalid plugin name: ${plugin.name}`);
    }
    if (this.#mounted.has(plugin.name)) {
      throw new Error(`plugin already registered: ${plugin.name}`);
    }
    this.#mounted.set(plugin.name, {
      plugin: plugin as unknown as DouPlugin,
      enabled: plugin.defaultEnabled ?? false,
      status: "disabled",
      error: "",
      config: {},
      actions: new Map(),
      routes: new Map(),
      cleanups: [],
    });
  }

  async start(): Promise<void> {
    await mkdir(this.root, { recursive: true, mode: 0o700 });
    await chmod(this.root, 0o700).catch(() => {});
    const loaded = await readJsonFile<StoredPluginsFile>(this.configFile, { plugins: {} });
    this.#stored = { plugins: loaded?.plugins && typeof loaded.plugins === "object" ? loaded.plugins : {} };
    for (const name of this.#mounted.keys()) {
      await this.#mount(name);
    }
  }

  reload(name: string, patch?: { enabled?: boolean; config?: ConfigUpdate }): Promise<PluginSummary> {
    const updated = this.#updating.then(() => this.#reload(name, patch));
    this.#updating = updated.then(() => {}, () => {});
    return updated;
  }

  async #reload(name: string, patch?: { enabled?: boolean; config?: ConfigUpdate }): Promise<PluginSummary> {
    const entry = this.#mounted.get(name);
    if (!entry) throw new Error(`unknown plugin: ${name}`);
    if (patch) {
      // All plugins share the file; retain settings saved by the local admin CLI as well.
      const stored = await readJsonFile(this.configFile, this.#stored);
      const current = stored?.plugins?.[name] ?? {};
      const config = current.config ?? {};
      const update = {
        enabled: patch.enabled ?? current.enabled ?? entry.enabled,
        config: typeof patch.config === "function" ? patch.config(config) : patch.config ?? config,
      };
      const next = { ...stored, plugins: { ...stored?.plugins, [name]: update } };
      await writeAtomicJson(this.configFile, next);
      this.#stored = next;
    }
    await this.#unmount(entry);
    await this.#mount(name);
    return this.#summary(entry);
  }

  async #unmount(entry: MountedPlugin): Promise<void> {
    entry.actions.clear();
    delete entry.matchReply;
    entry.routes.clear();
    const cleanups = entry.cleanups.splice(0).reverse();
    for (const fn of cleanups) {
      try { await fn(); } catch {}
    }
    entry.status = "disabled";
    entry.error = "";
  }

  async #mount(name: string): Promise<void> {
    const entry = this.#mounted.get(name);
    if (!entry) return;
    const saved = this.#stored.plugins[name];
    entry.enabled = saved?.enabled ?? entry.plugin.defaultEnabled ?? false;
    const rawConfig = saved?.config ?? {};
    if (!entry.enabled) {
      entry.status = "disabled";
      entry.error = "";
      try { entry.config = validateConfig(entry.plugin.configSchema, rawConfig); } catch { entry.config = rawConfig; }
      return;
    }
    try {
      const validated = validateConfig(entry.plugin.configSchema, rawConfig);
      entry.config = validated;
      const dataDir = join(this.root, "data", name);
      await mkdir(dataDir, { recursive: true, mode: 0o700 });
      await chmod(dataDir, 0o700).catch(() => {});
      const ctx: PluginContext = {
        name,
        dataDir,
        workspace: this.#workspace,
        channels: this.#channels,
        matchReply: match => { entry.matchReply = match; },
        action: (actionName, spec) => {
          if (!/^[a-z][a-z0-9-]{0,31}$/u.test(actionName)) throw new Error(`invalid plugin action name: ${actionName}`);
          entry.actions.set(actionName, spec);
        },
        route: (method, path, handler) => {
          const normalized = path.startsWith("/") ? path : "/" + path;
          entry.routes.set(`${method} ${normalized}`, handler);
        },
        effect: cleanup => {
          entry.cleanups.push(cleanup);
        },
        saveConfig: async config => {
          await this.reload(name, { config });
        },
      };
      await entry.plugin.apply(ctx, validated);
      entry.status = "active";
      entry.error = "";
    } catch (error) {
      await this.#unmount(entry);
      entry.status = "error";
      console.error(`Dou could not load the ${name} plugin:`, errorMessage(error));
      entry.error = error instanceof PluginSetupError ? error.message : `${entry.plugin.title}插件的设置不对，没能打开`;
    }
  }

  matchReply(...args: Parameters<ReplyMatcher>): PluginReply | undefined {
    for (const [plugin, entry] of this.#mounted) {
      if (entry.status !== "active") continue;
      const reply = entry.matchReply?.(...args);
      if (reply) return { ...reply, plugin };
    }
  }

  async invoke(pluginName: string, actionName: string, args: Record<string, unknown>, callCtx: PluginActionContext): Promise<unknown> {
    const entry = this.#mounted.get(pluginName);
    if (!entry) throw new Error(`unknown plugin: ${pluginName}`);
    if (entry.status !== "active") {
      throw new Error(`plugin "${pluginName}" is ${entry.status}${entry.error ? `: ${entry.error}` : ""}`);
    }
    const action = entry.actions.get(actionName);
    if (!action) {
      const available = [...entry.actions.keys()].join(", ");
      throw new Error(`unknown action "${actionName}" for plugin "${pluginName}" (available: ${available || "none"})`);
    }
    return await action.execute(args, callCtx);
  }

  async handleRoute(method: string, pathname: string, query: URLSearchParams, body: () => Promise<unknown>, requireLocal: () => void): Promise<{ found: true; data: unknown } | { found: false }> {
    const match = /^\/v1\/plugins\/([a-z][a-z0-9-]*)(\/.*)?$/u.exec(pathname);
    if (!match) return { found: false };
    const pluginName = match[1]!;
    const subPath = match[2] || "/";
    // A route is briefly unmounted while its new settings are being applied.
    await this.#updating;
    const entry = this.#mounted.get(pluginName);
    if (method === "POST" && subPath === "/config") {
      const payload = await body();
      if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
        throw new Error("send { enabled?, config? }");
      }
      const { enabled, config } = payload as { enabled?: unknown; config?: unknown };
      if (enabled !== undefined && typeof enabled !== "boolean") throw new Error("enabled must be boolean");
      if (config !== undefined && (!config || typeof config !== "object" || Array.isArray(config))) {
        throw new Error("config must be object");
      }
      let update: ConfigUpdate | undefined = config as Record<string, unknown> | undefined;
      if (config && entry?.plugin.localConfigOnly) {
        requireLocal();
        const supplied = { ...config } as Record<string, unknown>;
        for (const [field, schema] of Object.entries(entry.plugin.configSchema.properties)) {
          if (schema.secret && supplied[field] === "***") delete supplied[field];
        }
        update = current => ({ ...current, ...supplied });
      }
      return { found: true, data: await this.reload(pluginName, { enabled, config: update }) };
    }
    if (!entry || entry.status !== "active") return { found: false };
    const handler = entry.routes.get(`${method} ${subPath}`);
    if (!handler) return { found: false };
    return { found: true, data: await handler({ method, path: subPath, query, body, requireLocal }) };
  }

  #summary(entry: MountedPlugin): PluginSummary {
    return {
      name: entry.plugin.name,
      title: entry.plugin.title,
      description: entry.plugin.description,
      enabled: entry.enabled,
      status: entry.status,
      error: entry.error,
      configSchema: entry.plugin.configSchema,
      config: redactField(entry.plugin.configSchema, entry.config) as Record<string, unknown>,
      actions: [...entry.actions.entries()].map(([name, spec]) => ({
        name,
        usage: spec.usage,
        description: spec.description,
        readonly: Boolean(spec.readonly),
      })),
    };
  }

  list(): PluginSummary[] {
    return [...this.#mounted.values()].map(entry => this.#summary(entry));
  }

  promptSection(): string {
    const active = [...this.#mounted.values()].filter(e => e.status === "active" && e.actions.size > 0);
    if (!active.length) return "";
    const blocks = active.map(entry => {
      const lines = [...entry.actions.values()].map(a => `  - \`${a.usage}\` — ${a.description}`);
      return `- **${entry.plugin.name}** (${entry.plugin.description}):\n${lines.join("\n")}`;
    });
    return `Installed Dou plugins (invoked via \`dou-tool <plugin> <action>\`; credentials and safety guards are enforced in Dou Core):\n${blocks.join("\n")}`;
  }

  async close(): Promise<void> {
    for (const entry of this.#mounted.values()) {
      await this.#unmount(entry);
    }
  }
}
