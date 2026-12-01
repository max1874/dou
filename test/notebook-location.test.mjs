import assert from "node:assert/strict";
import { cp, mkdir, mkdtemp, readFile, readdir, realpath, rename, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import test from "node:test";
import { location, workspaceState } from "../src/local.ts";

async function temporaryRoot(t) {
  // Keep the Darwin socket pathname short, including after canonicalizing /tmp.
  const base = await realpath(await mkdtemp(join(process.platform === "darwin" ? "/tmp" : tmpdir(), "dou-book-")));
  t.after(() => rm(base, { recursive: true, force: true }));
  return base;
}

async function identify(_path, stat) {
  return { volume: String(stat.dev), inode: String(stat.ino), birth: String(stat.birthtimeNs) };
}

test("only the enrolled directory reconnects at its old path, even on an enrollment retry", async t => {
  const base = await temporaryRoot(t);
  const notes = join(base, "Notes");
  const stateBase = join(base, "state");
  const state = workspaceState(notes, stateBase);
  const record = join(state, "notebook.json");
  await mkdir(notes);
  await writeFile(join(notes, "Day.md"), "Meet at the ferry.\n");
  await cp(notes, join(base, "copy"), { recursive: true });
  const first = await location(notes, identify, state, true);
  const binding = await readFile(record);

  let occupant = "original";
  async function openWith(next) {
    if (next !== occupant) {
      if (occupant !== "absent") await rename(notes, join(base, occupant));
      if (next !== "absent") await rename(join(base, next), notes);
      occupant = next;
    }
    for (const enroll of [false, true]) {
      const attempt = location(notes, identify, state, enroll);
      if (next === "original") {
        const reopened = await attempt;
        assert.equal(reopened.workspace, notes);
        assert.equal(reopened.state, first.state);
        assert.equal(reopened.socket, first.socket);
      } else {
        await assert.rejects(attempt, next === "copy" ? /和原来的笔记不一致/u : /找不到原笔记文件夹/u);
      }
      assert.deepEqual(await readFile(record), binding);
      assert.deepEqual(await readdir(stateBase), [basename(state)]);
    }
  }
  const occupants = ["original", "copy", "absent"];
  for (const before of occupants) {
    for (const after of occupants) {
      await openWith(before);
      await openWith(after);
    }
  }
});

test("any retained history or pairing requires the owner's first enrollment", async t => {
  const base = await temporaryRoot(t);
  const notes = join(base, "Notes");
  await mkdir(notes);
  let cases = [[]];
  for (const entry of ["app.json", "state.json", "memory"]) {
    cases = cases.flatMap(entries => [entries, [...entries, entry]]);
  }
  for (const [i, entries] of cases.entries()) {
    const state = workspaceState(notes, join(base, String(i)));
    const record = join(state, "notebook.json");
    await mkdir(state, { mode: 0o700, recursive: true });
    await writeFile(join(state, "host.log"), "Started\n");
    for (const entry of entries) {
      if (entry === "memory") await mkdir(join(state, entry));
      else await writeFile(join(state, entry), "{}");
    }
    if (entries.length === 0) {
      await location(notes, identify, state, false);
      await assert.rejects(readFile(record), { code: "ENOENT" });
      await location(notes, identify, state, true);
      assert.equal(JSON.parse(await readFile(record, "utf8")).path, notes);
    } else {
      const before = (await readdir(state)).sort();
      for (const enroll of [false, true]) {
        await assert.rejects(location(notes, identify, state, enroll), /请在主 Mac 的 Dou 中确认笔记文件夹/u);
        assert.deepEqual((await readdir(state)).sort(), before);
      }
    }
  }
});
