import assert from "node:assert/strict";
import { mkdir, mkdtemp, realpath, rename, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { location, workspaceState } from "../src/local.ts";

test("notes picked again at a new place keep the state their first selection named", async t => {
  // Keep the Darwin socket pathname short, including after canonicalizing /tmp.
  const base = await realpath(await mkdtemp(join(process.platform === "darwin" ? "/tmp" : tmpdir(), "dou-book-")));
  t.after(() => rm(base, { recursive: true, force: true }));
  const notes = join(base, "Notes"), moved = join(base, "Moved");
  const state = workspaceState(notes, join(base, "state"));
  await mkdir(notes);
  await mkdir(state, { recursive: true, mode: 0o700 });
  // History from before any location record (scripts/dev-service.ts seeds one) opens as it is.
  await writeFile(join(state, "state.json"), "{}");

  const first = await location(notes, state);
  assert.deepEqual([first.workspace, first.original], [notes, notes]);

  await rename(notes, moved);
  await assert.rejects(location(notes, state), /重新选择它现在的位置/u);

  await writeFile(join(state, "notebook.json"), JSON.stringify({ original: notes, path: moved }));
  const picked = await location(moved, state);
  assert.deepEqual([picked.workspace, picked.original, picked.state, picked.socket], [moved, notes, first.state, first.socket]);
});
