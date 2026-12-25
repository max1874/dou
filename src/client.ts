import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { location } from "./local.ts";
import { errorMessage } from "./harness.ts";

// Dou Core's entry, started by the Mac app and older supervisors: `--serve` runs the service, `--prepare-workspace` readies a
// notes folder during setup. Dou had a terminal entrance here until 2026-12-08; it is used through its apps.
const clean = (text: string) => text.replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F]/gu, "");
const coreDirectory = fileURLToPath(new URL("../", import.meta.url));
const embedded = coreDirectory.endsWith("/Contents/Resources/DouCore/");

// What `work` finds, or nothing when the path it looks at does not exist.
async function unlessMissing<T>(work: Promise<T>) {
  try { return await work; } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}

function configDirectory() {
  return process.env.DOU_CONFIG_DIR || join(homedir(), ".config/dou");
}

// The launcher install-macos --autostart wrote, and the Mac app's copy of it: the Mac mini starts this way, its keys in the
// env file beside the launcher.
async function legacyInstallation(config: string, workspace?: string) {
  const saved = await unlessMissing(readFile(join(config, "autostart.primary"), "utf8")) ?? await unlessMissing(readFile(join(config, "autostart"), "utf8"));
  if (saved === undefined) return;
  const lines = saved.trimEnd().split("\n");
  if (workspace && lines[4] !== workspace) return;
  if (lines.length !== 5 || !lines.every(path => isAbsolute(path))) throw new Error("原来的 Dou 启动配置不完整。");
  return { state: lines[1]!, folder: lines[4]! };
}

// Supervisors name the state. Those built before DOU_HOST_STATE pass the workspace their launcher names.
async function serveLocation(directory: string) {
  return location(directory, process.env.DOU_HOST_STATE || (await legacyInstallation(configDirectory(), directory))?.state);
}

async function main() {
  if (embedded) {
    // A migrated legacy supervisor can still start this script with only the system PATH.
    const bin = join(coreDirectory, "bin");
    process.env.PATH = [bin, ...(process.env.PATH ?? "/usr/bin:/bin").split(":").filter(path => path !== bin)].join(":");
  }
  const args = process.argv.slice(2).map(arg => /^-workspace(?:=|$)/u.test(arg) ? "-" + arg : arg);
  const { values } = parseArgs({ args, options: {
    workspace: { type: "string" },
    serve: { type: "boolean" },
    "prepare-workspace": { type: "boolean" },
    "author-name": { type: "string" },
    "author-email": { type: "string" },
  } });
  if (values["prepare-workspace"]) {
    const { prepareWorkspace } = await import("./service.ts");
    await prepareWorkspace(values.workspace ?? ".", values["author-name"], values["author-email"]);
    return;
  }
  if (!values.serve) throw new Error("usage: client.ts --serve | --prepare-workspace [--workspace DIR]");
  const stamp = () => {
    const d = new Date(Date.now() + 8 * 3_600_000);
    return `[${d.toISOString().slice(0, 19).replace("T", " ")}]`;
  };
  for (const method of ["log", "warn", "error"] as const) {
    const original = console[method].bind(console);
    console[method] = (...items: unknown[]) => original(stamp(), ...items);
  }
  const { serve } = await import("./service.ts");
  await serve(await serveLocation(values.workspace ?? "."));
}

try {
  await main();
} catch (error) {
  console.error("dou:", clean(errorMessage(error)));
  // Whatever the failed start had already opened would keep the process alive, and its supervisor waiting on it.
  process.exit((error as NodeJS.ErrnoException).code === "DOU_GIT_IDENTITY" ? 78 : 1);
}
