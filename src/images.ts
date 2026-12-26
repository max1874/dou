import { execFile } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { existsSync, rmSync, statSync, utimesSync } from "node:fs";
import { mkdir, readdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { extname, join } from "node:path";
import { promisify } from "node:util";
import { when } from "./schedule.ts";

const run = promisify(execFile);

const textExts = new Set([
  ".txt", ".md", ".markdown", ".csv", ".tsv", ".json", ".jsonl", ".yaml", ".yml", ".toml",
  ".xml", ".log", ".srt", ".vtt", ".html", ".htm", ".js", ".ts", ".mts", ".tsx", ".jsx",
  ".py", ".go", ".rs", ".swift", ".sh", ".sql", ".css",
]);
const documentExts = new Set([".doc", ".docx", ".rtf", ".odt", ".webarchive", ".pdf"]);
const maxInlineFileBytes = 5_500;

// Pictures and documents are read with what each platform has: on a Mac sips, textutil and PDFKit; on the server
// (a Linux container) ImageMagick, pandoc and poppler, installed by the Dockerfile.
const mac = process.platform === "darwin";

// Writes `input` as a JPEG of at most `pixels` pixels to `output`.
async function redraw(input: string, output: string, pixels: number) {
  if (!mac) {
    await run("convert", [`${input}[0]`, "-auto-orient", "-resize", `${pixels}@>`, "-quality", "85", `jpg:${output}`], { timeout: 20_000 });
    return;
  }
  const { stdout } = await run("sips", ["-g", "pixelWidth", "-g", "pixelHeight", input], { timeout: 20_000 });
  const [width = 0, height = 0] = ["pixelWidth", "pixelHeight"].map(key => Number(new RegExp(`${key}: (\\d+)`, "u").exec(stdout)?.[1]));
  if (!width || !height) throw new Error("no size");
  const scale = Math.min(1, Math.sqrt(pixels / (width * height)));
  const size = scale < 1 ? ["-z", String(Math.max(1, Math.round(height * scale))), String(Math.max(1, Math.round(width * scale)))] : [];
  await run("sips", ["-s", "format", "jpeg", "-s", "formatOptions", "85", ...size, input, "--out", output], { timeout: 20_000 });
}

// A GIF's frames, at most this many, evenly from its first to its last.
const maxFrames = 9;
const frames = [
  'ObjC.import("AppKit");',
  "function run([input, output, pixels, most]) {",
  "  const gif = $.NSBitmapImageRep.imageRepWithData($.NSData.dataWithContentsOfFile(input));",
  "  const count = Number(ObjC.unwrap(gif.valueForProperty($.NSImageFrameCount))) || 1;",
  "  const shown = Math.min(count, most), across = Math.ceil(Math.sqrt(shown)), down = Math.ceil(shown / across);",
  "  const scale = Math.min(1, Math.sqrt(pixels / (gif.pixelsWide * across * gif.pixelsHigh * down)));",
  "  const [width, height] = [gif.pixelsWide, gif.pixelsHigh].map(side => Math.max(1, Math.floor(side * scale)));",
  "  const sheet = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(",
  "    null, width * across, height * down, 8, 4, true, false, $.NSDeviceRGBColorSpace, 0, 0);",
  "  $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(sheet));",
  "  $.NSColor.whiteColor.set;",
  "  $.NSRectFill($.NSMakeRect(0, 0, width * across, height * down));",
  "  for (let i = 0; i < shown; i++) {",
  "    gif.setPropertyWithValue($.NSImageCurrentFrame, $(Math.round(i * (count - 1) / Math.max(1, shown - 1))));",
  "    gif.drawInRectFromRectOperationFractionRespectFlippedHints(",
  "      $.NSMakeRect(i % across * width, (down - 1 - Math.floor(i / across)) * height, width, height), $.NSZeroRect, $.NSCompositingOperationSourceOver, 1, false, $());",
  "  }",
  "  const jpeg = sheet.representationUsingTypeProperties($.NSBitmapImageFileTypeJPEG, $({ NSImageCompressionFactor: 0.85 }));",
  '  if (!jpeg.writeToFileAtomically(output, true)) throw new Error("not written");',
  "  return count;",
  "}",
].join("\n");

// Writes the frames of the GIF `input` side by side, in reading order, as one JPEG of at most `pixels` pixels to `output`,
// and returns how many frames the GIF has.
async function redrawFrames(input: string, output: string, pixels: number) {
  if (mac) {
    const { stdout } = await run("/usr/bin/osascript", ["-l", "JavaScript", "-e", frames, input, output, String(pixels), String(maxFrames)], { timeout: 20_000 });
    return Number(stdout);
  }
  const { stdout } = await run("identify", ["-format", "%n\n", `gif:${input}`], { timeout: 20_000 });
  const count = Number.parseInt(stdout, 10), shown = Math.min(count, maxFrames), across = Math.ceil(Math.sqrt(shown));
  const picked = new Set(Array.from({ length: shown }, (_, index) => Math.round(index * (count - 1) / Math.max(1, shown - 1))));
  const left = Array.from({ length: count }, (_, index) => index).filter(index => !picked.has(index));
  await run("montage", ["(", `gif:${input}`, "-coalesce", ...left.length ? ["-delete", left.join(",")] : [],
    "-resize", `${Math.floor(pixels / (across * Math.ceil(shown / across)))}@>`, ")",
    "-tile", `${across}x`, "-geometry", "+0+0", "-background", "white", "-quality", "85", `jpg:${output}`], { timeout: 20_000 });
  return count;
}

const pdfKit = [
  'ObjC.import("PDFKit");',
  "function run(argv) {",
  "  const doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(argv[0]));",
  '  if (!doc || !doc.string) return "";',
  "  return ObjC.unwrap(doc.string);",
  "}",
].join("\n");

// The text of a document; pandoc reads neither .doc nor .webarchive, so the server has none for them.
async function documentText(ext: string, path: string) {
  const options = { timeout: 25_000, maxBuffer: 8 << 20 };
  if (mac) {
    return ext === ".pdf"
      ? (await run("/usr/bin/osascript", ["-l", "JavaScript", "-e", pdfKit, path], options)).stdout
      : (await run("/usr/bin/textutil", ["-convert", "txt", "-stdout", path], options)).stdout;
  }
  if (ext === ".pdf") return (await run("pdftotext", ["-enc", "UTF-8", path, "-"], options)).stdout;
  if (ext === ".doc" || ext === ".webarchive") return "";
  return (await run("pandoc", ["-t", "plain", "--wrap=none", path], options)).stdout;
}

export type SavedFile = {
  name: string;
  path: string;
  size: number;
  textPath?: string;
  source?: { message?: string; at?: number; quoted?: true };
  preview: string;
  truncated: boolean;
};

function sanitizeFileName(raw: string): string {
  const base = raw.split(/[\\/]/u).pop()?.trim() || "file";
  const cleaned = base.replace(/[^\p{L}\p{N}._() -]+/gu, "_").replace(/^[. ]+/u, "").slice(0, 120).trim();
  return cleaned || "file";
}

function truncateUtf8(text: string, maxBytes: number): { text: string; truncated: boolean } {
  if (Buffer.byteLength(text, "utf8") <= maxBytes) return { text, truncated: false };
  let lo = 0, hi = text.length;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (Buffer.byteLength(text.slice(0, mid), "utf8") <= maxBytes) lo = mid;
    else hi = mid - 1;
  }
  return { text: text.slice(0, lo), truncated: true };
}

function formatSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

// The images Max sends, kept in the private state by the hash of their bytes, as long as a task or the history refers to
// one. Each is redrawn as a JPEG of about 2.5 megapixels: the model scales every image to about 1300×1300
// anyway, and a picture the provider would refuse (too many pixels, too many bytes, corrupt) would otherwise be refused
// again with every later message that shows the history. A GIF is redrawn as its frames side by side, and is itself kept
// beside that JPEG, under the same name, for the apps to play (2026-12-26: one Max sent stood still).
const accepted = [
  (bytes: Buffer) => bytes.subarray(0, 3).equals(Buffer.of(0xff, 0xd8, 0xff)),
  (bytes: Buffer) => bytes.subarray(0, 4).equals(Buffer.of(0x89, 0x50, 0x4e, 0x47)),
  (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "GIF8",
  (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "RIFF" && bytes.subarray(8, 12).toString("latin1") === "WEBP",
  (bytes: Buffer) => ["ftypheic", "ftypheix", "ftypmif1"].includes(bytes.subarray(4, 12).toString("latin1")),
];
const maxBytes = 32 << 20;
// A GIF reaches the apps in one relay frame (16 MiB, docs/relay.md) as base64; a larger one is a still picture.
const maxMoving = 12_000_000;
const maxPixels = 2_500_000;
// An image saved this recently is not pruned: the message carrying it may not be a task yet.
const settling = 10 * 60_000;

// Where the GIF behind the JPEG at `file` is kept.
const gifOf = (file: string) => file.replace(/\.jpg$/u, ".gif");

export class Images {
  readonly #dir: string;
  readonly #inboxDir: string;
  #lastPrune = -Infinity;

  constructor(state: string, inboxDir?: string) {
    this.#dir = join(state, "images");
    this.#inboxDir = inboxDir ?? join(state, "inbox");
  }

  // Returns the image's name in the store.
  async save(bytes: Buffer) {
    if (!accepted.some(matches => matches(bytes))) throw new Error("只看得懂 JPEG、PNG、GIF、WebP 和 HEIC 图片");
    if (bytes.length > maxBytes) throw new Error("图片太大了，换一张 30 MB 以内的");
    const gif = bytes.subarray(0, 4).toString("latin1") === "GIF8" && bytes.length <= maxMoving;
    // A GIF is named apart from the still one it was kept as before 2026-12-26, which the apps may hold under that name.
    const name = `${createHash("sha256").update(bytes).update(gif ? "moving" : "").digest("hex").slice(0, 32)}.jpg`;
    const file = join(this.#dir, name), original = gifOf(file);
    // Saved again: touched, so a prune running now leaves it.
    const now = new Date();
    try {
      utimesSync(file, now, now);
      if (existsSync(original)) utimesSync(original, now, now);
      return name;
    } catch { /* New upload. */ }
    await mkdir(this.#dir, { recursive: true, mode: 0o700 });
    const scratch = join(this.#dir, `.${randomBytes(6).toString("hex")}`);
    try {
      await writeFile(scratch, bytes, { mode: 0o600 });
      // Renamed into place whole, so a crash never leaves a cut-off file under the picture's name.
      if (gif && await redrawFrames(scratch, scratch + ".jpg", maxPixels) > 1) await rename(scratch, original);
      else if (!gif) await redraw(scratch, scratch + ".jpg", maxPixels);
      await rename(scratch + ".jpg", file);
    } catch {
      throw new Error("这张图打不开");
    } finally {
      await rm(scratch, { force: true });
      await rm(scratch + ".jpg", { force: true });
    }
    return name;
  }

  // Whether an image is still kept, for a message that quotes it.
  has(name: string) {
    try { return statSync(join(this.#dir, name)).isFile(); } catch { return false; }
  }

  // Whether the image is a GIF, whose frames the model sees side by side.
  moving(name: string) {
    return existsSync(gifOf(join(this.#dir, name)));
  }

  // The image as a data: URL, the way the model takes it inline.
  async url(name: string) {
    const bytes = await readFile(join(this.#dir, name)).catch(() => { throw new Error("这张图已经不在了"); });
    return `data:image/jpeg;base64,${bytes.toString("base64")}`;
  }

  // The image as the apps show it: a GIF as it was sent.
  async shown(name: string) {
    const gif = await readFile(gifOf(join(this.#dir, name))).catch(() => undefined);
    return gif ? `data:image/gif;base64,${gif.toString("base64")}` : this.url(name);
  }

  // Deletes the images nothing refers to any more.
  async prune(keep: (name: string) => boolean) {
    // The directory now spans every year. Evicting a task need not rescan it on every message.
    const now = Date.now();
    if (now >= this.#lastPrune && now - this.#lastPrune < settling) return;
    this.#lastPrune = now;
    // Scratch files a crash left behind (named with a leading dot) go too, once they are old.
    for (const name of await readdir(this.#dir).catch(() => [])) {
      if (keep(name.replace(/\.gif$/u, ".jpg"))) continue;
      const file = join(this.#dir, name);
      // No await between checking its age and unlinking: a repeat upload can touch an
      // old file and immediately claim that same name for a new message.
      const saved = statSync(file, { throwIfNoEntry: false });
      if (saved && Date.now() - saved.mtimeMs > settling) rmSync(file, { force: true });
    }
  }

  // Saves a received file outside private state/workspace so the agent can inspect it, and extracts readable text for common formats.
  async saveFile(rawName: string, bytes: Buffer): Promise<SavedFile> {
    if (bytes.length > maxBytes) throw new Error("文件太大了，换一个 30 MB 以内的");
    const name = sanitizeFileName(rawName);
    const ext = extname(name).toLowerCase();
    const hash = createHash("sha256").update(bytes).digest("hex");
    const directory = join(this.#inboxDir, "originals", hash);
    await mkdir(directory, { recursive: true, mode: 0o700 });
    let leaf = name;
    if (Buffer.byteLength(leaf) > 255) leaf = Buffer.byteLength("original" + ext) <= 255 ? "original" + ext : "original";
    const filePath = join(directory, leaf);
    await writeFile(filePath, bytes, { mode: 0o600 });
    let extracted = "";
    try {
      if (textExts.has(ext)) {
        extracted = bytes.toString("utf8");
      } else if (documentExts.has(ext)) {
        extracted = await documentText(ext, filePath);
      }
    } catch {
      extracted = "";
    }

    extracted = extracted.replace(/\r\n?/gu, "\n").trim();
    const { text: preview, truncated } = truncateUtf8(extracted, maxInlineFileBytes);
    let textPath: string | undefined;
    if (extracted && (truncated || !textExts.has(ext))) {
      // Identical bytes can be interpreted differently as .rtf and .txt. Neither
      // conversion may claim a path in the originals or in the legacy flat inbox.
      const textDirectory = join(this.#inboxDir, "text");
      await mkdir(textDirectory, { recursive: true, mode: 0o700 });
      textPath = join(textDirectory, hash + ext + ".txt");
      await writeFile(textPath, extracted + "\n", { mode: 0o600 });
    }
    return { name, path: filePath, size: bytes.length, textPath, preview, truncated };
  }
}

// How the model sees the files sent with a message: each one's name and where it is kept, then as much of its text as fits.
export function attachments(files: readonly SavedFile[]): string {
  const perFileMax = Math.min(maxInlineFileBytes, Math.floor(8_000 / Math.max(1, files.length)));
  return files.map(f => {
    const { text: preview, truncated } = truncateUtf8(f.preview, perFileMax);
    const isTruncated = f.truncated || truncated;
    const source = f.source && `${f.source.quoted ? "引用消息中的附件" : "本条新发的附件"}${f.source.at ? `（${when(f.source.at)} 发的）` : ""}`;
    const meta = `（附件：${f.name}，${formatSize(f.size)}${source ? `，${source}` : ""}，原文件：${f.path}${f.textPath ? `，完整纯文本：${f.textPath}` : ""}）`;
    if (!preview) return meta + "\n（未能自动提取纯文本，可用 exec 工具按原文件路径检查内容。）";
    return `${meta}\n<attachment name="${f.name.replace(/"/gu, "'")}">\n${preview}${isTruncated ? "\n…（正文已截断，完整文本见上面的纯文本路径）" : ""}\n</attachment>`;
  }).join("\n\n");
}
