import { execFile } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { mkdir, readdir, readFile, rename, rm, stat, utimes, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { promisify } from "node:util";

const run = promisify(execFile);

// The images Max sends, kept in the private state by the hash of their bytes, as long as a task or the history refers to
// one. Each is redrawn by macOS's sips as a JPEG of about 2.5 megapixels: the model scales every image to about 1300×1300
// anyway, and a picture the provider would refuse (too many pixels, too many bytes, corrupt) would otherwise be refused
// again with every later message that shows the history.
const accepted = [
  (bytes: Buffer) => bytes.subarray(0, 3).equals(Buffer.of(0xff, 0xd8, 0xff)),
  (bytes: Buffer) => bytes.subarray(0, 4).equals(Buffer.of(0x89, 0x50, 0x4e, 0x47)),
  (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "GIF8",
  (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "RIFF" && bytes.subarray(8, 12).toString("latin1") === "WEBP",
  (bytes: Buffer) => ["ftypheic", "ftypheix", "ftypmif1"].includes(bytes.subarray(4, 12).toString("latin1")),
];
const maxBytes = 32 << 20;
const maxPixels = 2_500_000;
// An image saved this recently is not pruned: the message carrying it may not be a task yet.
const settling = 10 * 60_000;

export class Images {
  readonly #dir: string;

  constructor(state: string) {
    this.#dir = join(state, "images");
  }

  // Returns the image's name in the store.
  async save(bytes: Buffer) {
    if (!accepted.some(matches => matches(bytes))) throw new Error("只看得懂 JPEG、PNG、GIF、WebP 和 HEIC 图片");
    if (bytes.length > maxBytes) throw new Error("图片太大了，要小于 32 MiB");
    const name = `${createHash("sha256").update(bytes).digest("hex").slice(0, 32)}.jpg`;
    const file = join(this.#dir, name);
    // Saved again: touched, so a prune running now leaves it.
    const now = new Date();
    if (await utimes(file, now, now).then(() => true, () => false)) return name;
    await mkdir(this.#dir, { recursive: true, mode: 0o700 });
    const scratch = join(this.#dir, `.${randomBytes(6).toString("hex")}`);
    try {
      await writeFile(scratch, bytes, { mode: 0o600 });
      const { stdout } = await run("sips", ["-g", "pixelWidth", "-g", "pixelHeight", scratch], { timeout: 20_000 });
      const [width = 0, height = 0] = ["pixelWidth", "pixelHeight"].map(key => Number(new RegExp(`${key}: (\\d+)`, "u").exec(stdout)?.[1]));
      if (!width || !height) throw new Error();
      const scale = Math.min(1, Math.sqrt(maxPixels / (width * height)));
      const size = scale < 1 ? ["-z", String(Math.max(1, Math.round(height * scale))), String(Math.max(1, Math.round(width * scale)))] : [];
      await run("sips", ["-s", "format", "jpeg", "-s", "formatOptions", "85", ...size, scratch, "--out", scratch + ".jpg"], { timeout: 20_000 });
      // Renamed into place whole, so a crash never leaves a cut-off file under the picture's name.
      await rename(scratch + ".jpg", file);
    } catch {
      throw new Error("这张图打不开");
    } finally {
      await rm(scratch, { force: true });
      await rm(scratch + ".jpg", { force: true });
    }
    return name;
  }

  // The image as a data: URL, the way the model takes it inline.
  async url(name: string) {
    const bytes = await readFile(join(this.#dir, name)).catch(() => { throw new Error("这张图已经不在了"); });
    return `data:image/jpeg;base64,${bytes.toString("base64")}`;
  }

  // Deletes the images nothing refers to any more.
  async prune(keep: Set<string>) {
    // Scratch files a crash left behind (named with a leading dot) go too, once they are old.
    const names = (await readdir(this.#dir).catch(() => [])).filter(name => !keep.has(name));
    await Promise.all(names.map(async name => {
      const file = join(this.#dir, name);
      const saved = (await stat(file).catch(() => undefined))?.mtimeMs ?? Date.now();
      if (Date.now() - saved > settling) await rm(file, { force: true });
    }));
  }
}
