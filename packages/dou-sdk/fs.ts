import { chmod, link, lstat, mkdir, mkdtemp, readdir, readFile, realpath, rename, rm, writeFile } from "node:fs/promises";
import { extname, isAbsolute, join, relative, resolve } from "node:path";
import { maxPictureBytes, pictureData } from "./pictures.ts";
import { tool } from "./types.ts";
import type { SdkCallbacks, Tool } from "./types.ts";

const defaultReadLines = 120;
const maxReadChars = 8_000;
const queryContext = 2;
const readLimit = 4 << 20;
const writeLimit = 256 << 10;
const maxFound = 200;
const maxMatches = 80;
const maxScanMatches = 5_000;

const pathProp = { type: "string", description: "Workspace-relative file path" };

export const fsToolDefinitions: Tool[] = [
  tool(
    "read",
    "Read lines from a file in the workspace (1-based line numbers). Use negative start_line (e.g. -80) to read from the end of a file. An optional literal query returns matching lines with ±2 lines of context. Given a picture (jpeg, png or webp), you see it in the next message; a picture may be anywhere on this computer, such as a screenshot you just saved.",
    ["path"],
    {
      path: { type: "string", description: "Workspace-relative file path; for a picture, an absolute path works too" },
      start_line: { type: "integer", description: "1-based start line (default 1; negative counts back from end of file, e.g. -80)" },
      end_line: { type: "integer", minimum: 1, description: "Optional 1-based inclusive end line" },
      num_lines: { type: "integer", minimum: 1, description: `Optional line count from start_line (default ${defaultReadLines})` },
      query: { type: "string", description: "Optional short literal search term; returns matching lines with surrounding context" },
    },
  ),
  // Not "find": DeepSeek reserves that name when its built-in web search is declared.
  tool("locate", `List files in the workspace whose path contains every given word, up to ${maxFound}.`, ["words"], {
    words: { type: "string", description: "Space-separated words that must all appear in the path; case does not matter" },
  }),
  tool("grep", `Search text files in the workspace for a literal phrase; case does not matter. Returns up to ${maxMatches} lines as path:line: text (when more match, keeps first 20 and newest 60).`, ["phrase"], {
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

const pictureExt = /\.(?:jpe?g|png|webp|heic|heif|gif|tiff?|bmp)$/iu;

const missing = (error: unknown) => (error as NodeJS.ErrnoException).code === "ENOENT";

async function requireNewFile(full: string) {
  const existing = await lstat(full).catch(error => { if (!missing(error)) throw error; });
  if (existing) throw new Error("this file already exists; read it and change it with edit");
}

async function saveFile(full: string, content: string, original?: { bytes: Buffer; mode: number }) {
  const staging = await mkdtemp(join(resolve(full, ".."), ".dou-"));
  const temp = join(staging, "note");
  try {
    await writeFile(temp, content, { mode: original ? original.mode & 0o777 : 0o644 });
    if (original) {
      await chmod(temp, original.mode & 0o777);
      if ((await lstat(full)).mode !== original.mode || !original.bytes.equals(await readFile(full))) {
        throw new Error("保存前这篇笔记又有变化，请重新读取后再改。");
      }
      await rename(temp, full);
    } else {
      // A hard link appears whole and, unlike a rename, never replaces a note created meanwhile.
      await link(temp, full);
    }
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}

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

async function* walkFiles(rootReal: string, dir = "", scope?: string[]): AsyncGenerator<string> {
  const entries = await readdir(join(rootReal, dir), { withFileTypes: true });
  const name = scope?.[0];
  const rest = scope && scope.length > 1 ? scope.slice(1) : undefined;
  if (name === undefined) entries.sort((a, b) => (a.name < b.name ? -1 : 1));
  for (const entry of entries) {
    if ((name !== undefined && entry.name !== name) || skipDir(entry.name)) continue;
    const rel = dir ? `${dir}/${entry.name}` : entry.name;
    if (entry.isDirectory()) yield* walkFiles(rootReal, rel, rest);
    else if (!rest && entry.isFile() && searchableExt.has(extname(entry.name).toLowerCase())) yield rel;
  }
}

export type FsToolContext = {
  cwd: string;
  readPaths: Set<string>;
  protectedFiles: ReadonlySet<string>;
  /** Additional directories allowed for read-only inspection (e.g. discovered skill roots). */
  readonlyRoots?: readonly string[];
  beforeFileWrite?: SdkCallbacks["beforeFileWrite"];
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

// Pictures are read from anywhere, unlike text: screenshots are saved outside the workspace, and only a real picture is returned.
async function readPictureFile(root: string, path: string) {
  const full = await realpath(resolve(root, path)).catch(error => {
    throw missing(error) ? new Error(`file not found: ${path}`) : error;
  });
  const info = await lstat(full);
  if (!info.isFile()) throw new Error("path is not a regular file");
  const picture = info.size <= maxPictureBytes ? pictureData(await readFile(full)) : undefined;
  if (!picture) {
    throw new Error("only a jpeg, png or webp of up to 4 MB can be seen; make a copy that is with exec, then read the copy: sips -s format jpeg -Z 1800 <file> --out /tmp/<name>.jpg");
  }
  return { path, picture };
}

export function isFsTool(name: string): boolean {
  return name === "read" || name === "locate" || name === "grep" || name === "write" || name === "edit";
}

export async function executeFsTool(name: string, args: Record<string, unknown>, ctx: FsToolContext): Promise<{ picture?: string; [key: string]: unknown }> {
  const rootReal = await realpath(ctx.cwd);

  if (name === "read") {
    if (typeof args.path !== "string") throw new Error("invalid read arguments");
    const rawPath = args.path.trim();
    if (pictureExt.test(rawPath)) return readPictureFile(rootReal, rawPath);
    const query = typeof args.query === "string" ? args.query.trim().toLowerCase() : undefined;
    const rawStart = typeof args.start_line === "number"
      ? args.start_line
      : typeof args.offset === "number"
        ? (args.offset === 0 ? 1 : args.offset)
        : undefined;
    const endLineArg = typeof args.end_line === "number" ? args.end_line : undefined;
    const numLinesArg = typeof args.num_lines === "number" ? args.num_lines : undefined;
    if (rawStart !== undefined && (!Number.isSafeInteger(rawStart) || rawStart === 0)) throw new Error("start_line must be a non-zero integer");
    if (endLineArg !== undefined && (!Number.isSafeInteger(endLineArg) || endLineArg < 1)) throw new Error("end_line must be a positive integer");
    if (numLinesArg !== undefined && (!Number.isSafeInteger(numLinesArg) || numLinesArg < 1)) throw new Error("num_lines must be a positive integer");

    let resolved: { full: string; rel: string };
    try {
      resolved = (await resolveReadonlyExternal(rawPath, ctx.readonlyRoots ?? []))
        ?? (await resolveInside(rootReal, rawPath, true));
    } catch (error) {
      if (missing(error)) throw new Error(`file not found: ${rawPath}`);
      throw error;
    }
    const { full, rel } = resolved;
    const info = await lstat(full);
    if (info.size > readLimit) throw new Error("file is too large to read");
    const raw = await readFile(full, "utf8");
    if (!isAbsolute(rel)) ctx.readPaths.add(rel);
    const lines = raw ? raw.split("\n") : [];
    const totalLines = lines.length;

    if (query) {
      const hitIndices = lines.flatMap((line, i) => (line.toLowerCase().includes(query) ? [i] : []));
      if (!hitIndices.length) {
        return { path: rel, total_lines: totalLines, query, matches: 0, text: "No matching lines." };
      }
      const ranges: [number, number][] = [];
      for (const idx of hitIndices) {
        const from = Math.max(0, idx - queryContext);
        const to = Math.min(totalLines - 1, idx + queryContext);
        const prev = ranges.at(-1);
        if (prev && from <= prev[1] + 1) prev[1] = Math.max(prev[1], to);
        else ranges.push([from, to]);
      }
      const blocks = ranges.map(([from, to]) => {
        const out: string[] = [];
        for (let i = from; i <= to; i++) out.push(`${i + 1}: ${lines[i]}`);
        return out.join("\n");
      });
      const joined = blocks.join("\n---\n");
      if (joined.length <= maxReadChars) {
        return { path: rel, total_lines: totalLines, query, matches: hitIndices.length, text: joined };
      }
      const headBudget = Math.floor(maxReadChars * 0.35);
      const tailBudget = maxReadChars - headBudget;
      const head = joined.slice(0, headBudget);
      const tail = joined.slice(-tailBudget);
      return {
        path: rel,
        total_lines: totalLines,
        query,
        matches: hitIndices.length,
        truncated: true,
        text: `${head}\n… (omitted middle matches; use start_line/end_line to inspect a specific range) …\n${tail}`,
      };
    }

    if (totalLines === 0) {
      return { path: rel, total_lines: 0, start_line: 1, end_line: 0, text: "" };
    }
    const start = rawStart === undefined
      ? 1
      : rawStart < 0
        ? Math.max(1, totalLines + 1 + rawStart)
        : rawStart;
    if (start > totalLines) {
      throw new Error(`start_line ${start} is past end of file (${totalLines} lines)`);
    }
    const targetEnd = endLineArg !== undefined
      ? Math.min(totalLines, Math.max(start, endLineArg))
      : numLinesArg !== undefined
        ? Math.min(totalLines, start + numLinesArg - 1)
        : rawStart !== undefined && rawStart < 0
          ? totalLines
          : Math.min(totalLines, start + defaultReadLines - 1);

    const out: string[] = [];
    let chars = 0;
    let actualEnd = start - 1;
    for (let n = start; n <= targetEnd; n++) {
      let formatted = `${n}: ${lines[n - 1]}`;
      if (out.length === 0 && formatted.length > maxReadChars) {
        formatted = formatted.slice(0, maxReadChars) + "… (line truncated)";
      }
      if (out.length > 0 && chars + formatted.length + 1 > maxReadChars) break;
      out.push(formatted);
      chars += formatted.length + 1;
      actualEnd = n;
    }
    return {
      path: rel,
      total_lines: totalLines,
      start_line: start,
      end_line: actualEnd,
      text: out.join("\n"),
      ...(actualEnd < totalLines ? { next_line: actualEnd + 1 } : {}),
    };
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
    const allMatches: string[] = [];
    let hitScanCap = false;
    outer: for await (const rel of walkFiles(rootReal, "", under ? under.split("/") : undefined)) {
      const text = await readFile(join(rootReal, rel), "utf8").catch(() => "");
      for (const [index, line] of text.split("\n").entries()) {
        if (!line.toLowerCase().includes(phrase)) continue;
        allMatches.push(`${rel}:${index + 1}: ${line.trim().slice(0, 240)}`);
        if (allMatches.length >= maxScanMatches) {
          hitScanCap = true;
          break outer;
        }
      }
    }
    if (allMatches.length <= maxMatches) return { matches: allMatches };
    const headCount = 20;
    const tailCount = maxMatches - headCount;
    const omitted = allMatches.length - maxMatches;
    return {
      matches: [
        ...allMatches.slice(0, headCount),
        `… (${omitted}${hitScanCap ? "+" : ""} middle matches omitted; showing first ${headCount} and newest ${tailCount})`,
        ...allMatches.slice(-tailCount),
      ],
      total_matches: allMatches.length,
      more: true,
    };
  }

  if (name === "write") {
    if (typeof args.path !== "string" || typeof args.content !== "string") throw new Error("invalid write arguments");
    if (Buffer.byteLength(args.content) > writeLimit) throw new Error("content is too large for one file");
    const { full, rel } = await resolveInside(rootReal, args.path, false);
    const baseName = rel.split("/").at(-1)!.toLowerCase();
    if (ctx.protectedFiles.has(baseName)) {
      throw new Error(`${rel} is protected and cannot be changed here; tell the user what you would change`);
    }
    await requireNewFile(full);
    await ctx.beforeFileWrite?.(rel, args.content);
    ctx.onBeforeWrite?.("write", rel);
    await mkdir(resolve(full, ".."), { recursive: true });
    await saveFile(full, args.content);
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
    const bytes = await readFile(full);
    let body: string;
    try {
      body = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
    } catch {
      throw new Error("这篇笔记需要先转换为 UTF-8 才能编辑，已保留原文件。");
    }
    const count = args.old_text ? body.split(args.old_text).length - 1 : 0;
    if (count !== 1) {
      throw new Error(count ? `old_text occurs ${count} times; include more surrounding text` : "old_text does not occur in the file; copy it exactly");
    }
    const updated = body.replace(args.old_text, () => args.new_text as string);
    const info = await lstat(full);
    await ctx.beforeFileWrite?.(rel, updated);
    ctx.onBeforeWrite?.("edit", rel);
    await saveFile(full, updated, { bytes, mode: info.mode });
    return { path: rel, created: false };
  }

  throw new Error(`unknown fs tool: ${name}`);
}
