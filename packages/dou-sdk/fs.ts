import { lstat, mkdir, readdir, readFile, realpath, rename, rm, writeFile } from "node:fs/promises";
import { extname, isAbsolute, join, relative, resolve } from "node:path";
import { tool } from "./types.ts";
import type { Tool } from "./types.ts";

const pageSize = 4000;
const readLimit = 4 << 20;
const writeLimit = 256 << 10;
const maxFound = 200;
const maxMatches = 80;

const pathProp = { type: "string", description: "Workspace-relative file path" };

export const fsToolDefinitions: Tool[] = [
  tool("read", "Read a file in the workspace. An optional literal query returns only matching lines with line numbers.", ["path"], {
    path: pathProp,
    query: { type: "string", description: "Optional short literal search term" },
    offset: { type: "integer", minimum: 0, description: "Use the preceding result's next_offset with the same path and query" },
  }),
  // Not "find": DeepSeek reserves that name when its built-in web search is declared.
  tool("locate", `List files in the workspace whose path contains every given word, up to ${maxFound}.`, ["words"], {
    words: { type: "string", description: "Space-separated words that must all appear in the path; case does not matter" },
  }),
  tool("grep", `Search text files in the workspace for a literal phrase; case does not matter. Returns up to ${maxMatches} lines as path:line: text.`, ["phrase"], {
    phrase: { type: "string" },
    under: { type: "string", description: "Optional directory or file to search instead of the whole workspace" },
  }),
  tool("write", "Create a new file in the workspace. Parent directories are created. Use edit to change an existing file.", ["path", "content"], {
    path: pathProp,
    content: { type: "string", description: "Complete content of the new file" },
  }),
  tool("edit", "Replace one exact passage of a file already read in this turn. Everything else stays unchanged.", ["path", "old_text", "new_text"], {
    path: pathProp,
    old_text: { type: "string", description: "Exact text from the file that occurs once" },
    new_text: { type: "string" },
  }),
];

const skipDir = (name: string) =>
  name.startsWith(".") || name.toLowerCase().endsWith(".noindex") || ["artifacts", "node_modules", ".venv"].includes(name.toLowerCase());

const searchableExt = new Set([".md", ".txt", ".json", ".yaml", ".yml", ".toml", ".ts", ".js", ".mjs", ".swift", ".kt", ".go", ".rs", ".sh"]);

const missing = (error: unknown) => (error as NodeJS.ErrnoException).code === "ENOENT";

function validateRelative(rawPath: string) {
  const cleaned = rawPath.trim().replace(/^\/+/u, "");
  if (!cleaned || isAbsolute(rawPath) || /[\\:\x00-\x1f\x7f]/u.test(cleaned)) {
    throw new Error("use a workspace-relative path");
  }
  const segments = cleaned.split("/");
  if (segments.some(seg => !seg || seg === "." || seg === ".." || skipDir(seg))) {
    throw new Error("path must stay inside the workspace outside hidden or ignored directories");
  }
  return segments;
}

async function resolveInside(rootReal: string, rawPath: string, mustExist: boolean) {
  const segments = validateRelative(rawPath);
  const candidate = resolve(rootReal, ...segments);
  const rel = relative(rootReal, candidate);
  if (rel === ".." || rel.startsWith("../") || isAbsolute(rel)) {
    throw new Error("path escapes workspace");
  }
  if (mustExist) {
    const info = await lstat(candidate);
    if (!info.isFile()) throw new Error("path is not a regular file");
    const real = await realpath(candidate);
    const realRel = relative(rootReal, real);
    if (realRel === ".." || realRel.startsWith("../") || isAbsolute(realRel)) {
      throw new Error("path symlink escapes workspace");
    }
    return { full: real, rel: realRel };
  }
  return { full: candidate, rel };
}

async function* walkFiles(rootReal: string, dir = ""): AsyncGenerator<string> {
  const entries = await readdir(join(rootReal, dir), { withFileTypes: true });
  for (const entry of entries.sort((a, b) => (a.name < b.name ? -1 : 1))) {
    if (skipDir(entry.name)) continue;
    const rel = dir ? `${dir}/${entry.name}` : entry.name;
    if (entry.isDirectory()) yield* walkFiles(rootReal, rel);
    else if (entry.isFile() && searchableExt.has(extname(entry.name).toLowerCase())) yield rel;
  }
}

export type FsToolContext = {
  cwd: string;
  readPaths: Set<string>;
  protectedFiles: ReadonlySet<string>;
  /** Additional directories allowed for read-only inspection (e.g. discovered skill roots). */
  readonlyRoots?: readonly string[];
  onBeforeWrite?: (toolName: string, relPath: string) => void;
};

async function resolveReadonlyExternal(rawPath: string, readonlyRoots: readonly string[]) {
  if (!isAbsolute(rawPath) || !readonlyRoots.length) return undefined;
  const realTarget = await realpath(rawPath);
  const info = await lstat(realTarget);
  if (!info.isFile()) throw new Error("path is not a regular file");
  for (const root of readonlyRoots) {
    const realRoot = await realpath(root).catch(() => undefined);
    if (!realRoot) continue;
    const rel = relative(realRoot, realTarget);
    if (rel && rel !== ".." && !rel.startsWith("../") && !isAbsolute(rel)) {
      return { full: realTarget, rel: realTarget };
    }
  }
  throw new Error("path is outside workspace and skill directories");
}

export function isFsTool(name: string): boolean {
  return name === "read" || name === "locate" || name === "grep" || name === "write" || name === "edit";
}

export async function executeFsTool(name: string, args: Record<string, unknown>, ctx: FsToolContext): Promise<object> {
  const rootReal = await realpath(ctx.cwd);

  if (name === "read") {
    if (typeof args.path !== "string") throw new Error("invalid read arguments");
    const query = typeof args.query === "string" ? args.query.trim().toLowerCase() : undefined;
    const offset = typeof args.offset === "number" ? args.offset : 0;
    if (!Number.isSafeInteger(offset) || offset < 0) throw new Error("invalid read arguments");
    const { full, rel } = (await resolveReadonlyExternal(args.path.trim(), ctx.readonlyRoots ?? []))
      ?? (await resolveInside(rootReal, args.path, true));
    const info = await lstat(full);
    if (info.size > readLimit) throw new Error("file is too large to read");
    const raw = await readFile(full, "utf8");
    if (!isAbsolute(rel)) ctx.readPaths.add(rel);
    let body = raw;
    if (query) {
      body = raw.split("\n").flatMap((line, i) => (line.toLowerCase().includes(query) ? [`${i + 1}: ${line}\n`] : [])).join("") || "No matching lines.";
    }
    const runes = Array.from(body);
    if (offset > runes.length) throw new Error("offset is past the end of the file");
    const end = Math.min(offset + pageSize, runes.length);
    return { path: rel, text: runes.slice(offset, end).join(""), ...(end < runes.length ? { next_offset: end } : {}) };
  }

  if (name === "locate") {
    if (typeof args.words !== "string") throw new Error("invalid locate arguments");
    const words = args.words.toLowerCase().split(/\s+/u).filter(Boolean);
    if (!words.length) throw new Error("give at least one word");
    const paths: string[] = [];
    for await (const rel of walkFiles(rootReal)) {
      if (!words.every(w => rel.toLowerCase().includes(w))) continue;
      if (paths.length === maxFound) return { paths, more: true };
      paths.push(rel);
    }
    return { paths };
  }

  if (name === "grep") {
    if (typeof args.phrase !== "string") throw new Error("invalid grep arguments");
    const phrase = args.phrase.trim().toLowerCase();
    const under = typeof args.under === "string" ? args.under.replace(/\/+$/u, "") : undefined;
    if (!phrase) throw new Error("give a phrase to search for");
    const matches: string[] = [];
    for await (const rel of walkFiles(rootReal)) {
      if (under && rel !== under && !rel.startsWith(under + "/")) continue;
      const text = await readFile(join(rootReal, rel), "utf8").catch(() => "");
      for (const [index, line] of text.split("\n").entries()) {
        if (!line.toLowerCase().includes(phrase)) continue;
        if (matches.length === maxMatches) return { matches, more: true };
        matches.push(`${rel}:${index + 1}: ${line.trim().slice(0, 240)}`);
      }
    }
    return { matches };
  }

  if (name === "write") {
    if (typeof args.path !== "string" || typeof args.content !== "string") throw new Error("invalid write arguments");
    if (Buffer.byteLength(args.content) > writeLimit) throw new Error("content is too large for one file");
    const { full, rel } = await resolveInside(rootReal, args.path, false);
    const baseName = rel.split("/").at(-1)!.toLowerCase();
    if (ctx.protectedFiles.has(baseName)) {
      throw new Error(`${rel} is protected and cannot be changed here; tell the user what you would change`);
    }
    const existing = await lstat(full).catch(error => { if (!missing(error)) throw error; });
    if (existing) throw new Error("this file already exists; read it and change it with edit");
    ctx.onBeforeWrite?.("write", rel);
    const parent = resolve(full, "..");
    await mkdir(parent, { recursive: true });
    const temp = join(parent, `.${rel.split("/").at(-1)}.dou-tmp`);
    await rm(temp, { force: true });
    await writeFile(temp, args.content, { flag: "wx", mode: 0o644 });
    await rename(temp, full);
    const finalRel = relative(rootReal, await realpath(full));
    ctx.readPaths.add(finalRel);
    return { path: finalRel, created: true };
  }

  if (name === "edit") {
    if (typeof args.path !== "string" || typeof args.old_text !== "string" || typeof args.new_text !== "string") {
      throw new Error("invalid edit arguments");
    }
    const { full, rel } = await resolveInside(rootReal, args.path, true);
    const baseName = rel.split("/").at(-1)!.toLowerCase();
    if (ctx.protectedFiles.has(baseName)) {
      throw new Error(`${rel} is protected and cannot be changed here; tell the user what you would change`);
    }
    if (!ctx.readPaths.has(rel)) throw new Error("read the file before editing it");
    const body = await readFile(full, "utf8");
    const count = args.old_text ? body.split(args.old_text).length - 1 : 0;
    if (count !== 1) {
      throw new Error(count ? `old_text occurs ${count} times; include more surrounding text` : "old_text does not occur in the file; copy it exactly");
    }
    ctx.onBeforeWrite?.("edit", rel);
    const updated = body.replace(args.old_text, () => args.new_text as string);
    const parent = resolve(full, "..");
    const temp = join(parent, `.${rel.split("/").at(-1)}.dou-tmp`);
    await rm(temp, { force: true });
    const info = await lstat(full);
    await writeFile(temp, updated, { flag: "wx", mode: info.mode & 0o777 });
    await rename(temp, full);
    return { path: rel, created: false };
  }

  throw new Error(`unknown fs tool: ${name}`);
}
