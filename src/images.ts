import { createHash } from "node:crypto";
import { mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";

// The images Max sends, kept in the private state by the hash of their bytes, as long as a task or the history refers to
// one. The model takes JPEG, PNG, GIF and WebP, told apart by their first bytes, as the provider does.
const types = [
  ["jpg", "image/jpeg", (bytes: Buffer) => bytes.subarray(0, 3).equals(Buffer.of(0xff, 0xd8, 0xff))],
  ["png", "image/png", (bytes: Buffer) => bytes.subarray(0, 4).equals(Buffer.of(0x89, 0x50, 0x4e, 0x47))],
  ["gif", "image/gif", (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "GIF8"],
  ["webp", "image/webp", (bytes: Buffer) => bytes.subarray(0, 4).toString("latin1") === "RIFF" && bytes.subarray(8, 12).toString("latin1") === "WEBP"],
] as const;
const maxBytes = 16 << 20;

export class Images {
  readonly #dir: string;

  constructor(state: string) {
    this.#dir = join(state, "images");
  }

  // Returns the image's name in the store.
  async save(bytes: Buffer) {
    const type = types.find(([, , matches]) => matches(bytes));
    if (!type) throw new Error("只看得懂 JPEG、PNG、GIF 和 WebP 图片");
    if (bytes.length > maxBytes) throw new Error("图片太大了，要小于 16 MiB");
    const name = `${createHash("sha256").update(bytes).digest("hex").slice(0, 32)}.${type[0]}`;
    await mkdir(this.#dir, { recursive: true, mode: 0o700 });
    await writeFile(join(this.#dir, name), bytes, { mode: 0o600, flag: "wx" }).catch(error => {
      if (error.code !== "EEXIST") throw error;
    });
    return name;
  }

  // The image as a data: URL, the way the model takes it inline.
  async url(name: string) {
    const mime = types.find(([extension]) => name.endsWith("." + extension))![1];
    const bytes = await readFile(join(this.#dir, name)).catch(() => { throw new Error("这张图已经不在了"); });
    return `data:${mime};base64,${bytes.toString("base64")}`;
  }

  // Deletes the images nothing refers to any more.
  async prune(keep: Set<string>) {
    const names = await readdir(this.#dir).catch(() => []);
    await Promise.all(names.filter(name => !keep.has(name)).map(name => rm(join(this.#dir, name), { force: true })));
  }
}
