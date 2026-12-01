import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { executeFsTool } from "../packages/dou-sdk/fs.ts";
import { Workspace, taskCommitSubject } from "../src/workspace.ts";

for (const scope of ["", "Selected"]) {
  for (const overlap of [false, true]) {
    test(`note undo in ${scope || "the Git root"} preserves an editor's ${overlap ? "overlapping" : "independent"} change`, async t => {
      // Cover both line orders with reproducible, distinct text and filenames.
      for (const seed of [2, 7]) {
        const repo = await mkdtemp(join(tmpdir(), "dou-note-undo-"));
        t.after(() => rm(repo, { recursive: true, force: true }));
        const notes = join(repo, scope);
        const name = `行程 ${seed}.md`;
        const path = join(notes, name);
        const tracked = join(scope, name);
        const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" });
        git("init", "--quiet");
        await mkdir(notes, { recursive: true });
        const initial = Array.from({ length: 12 + seed }, (_, i) => `第 ${i + 1} 行 · ${seed}`).join("\n") + "\n";
        const first = `第 1 行 · ${seed}`;
        const last = `第 ${12 + seed} 行 · ${seed}`;
        const [old, other] = seed % 2 ? [last, first] : [first, last];
        const saved = `会合点 ${seed} 🚉`;
        const external = `编辑器批注 ${seed} ✍️`;
        const douOnly = initial.replace(old, saved);
        const combined = douOnly.replace(overlap ? saved : other, external);
        await writeFile(path, initial);
        if (scope) await writeFile(join(repo, name), "outside selection\n");
        git("add", "--all");
        git("commit", "--quiet", "-m", "Initial notes");
        if (scope) {
          await writeFile(join(repo, name), "staged by editor\n");
          git("add", "--", name);
          await writeFile(join(repo, name), "working copy from editor\n");
        }

        const ws = await Workspace.open(notes);
        await ws.prepareHistory();
        const baseline = await ws.dirtyFiles();
        const task = { id: seed, status: "已完成", prompt: "记下会合点", originals: randomUUID(), originalPaths: [], noteWrites: {} };
        const ctx = {
          cwd: notes, readPaths: new Set(), protectedFiles: new Set(),
          async beforeFileWrite(file, original, change) {
            const saved = await ws.beforeNoteWrite(task.originals, file, original, change);
            return () => {
              task.noteWrites[file] = saved.postimage;
              if (saved.saved) task.originalPaths.push(file);
            };
          },
        };
        await executeFsTool("read", { path: name }, ctx);
        await executeFsTool("edit", { path: name, old_text: old, new_text: saved }, ctx);
        assert.equal((await ws.note(name)).text, douOnly);
        // A separate editor saves after the SDK write, before Dou makes its commit.
        await writeFile(path, combined);
        task.changes = (await ws.reconcile(baseline, [], [name], task)).changes;
        assert.deepEqual(task.changes, [name]);
        const receipt = await ws.commit(task.changes, taskCommitSubject(task), task.prompt, task);
        assert.equal(git("rev-parse", "HEAD").trim(), receipt.revision);
        assert.equal(git("show", `HEAD:${tracked}`), douOnly);
        assert.equal(git("show", `:${tracked}`), douOnly);
        const reopened = await Workspace.open(notes);
        assert.equal((await reopened.note(name)).text, combined);
        if (overlap) {
          await assert.rejects(reopened.revert(receipt.revision, task), /同一处又改过/);
          assert.equal(git("rev-parse", "HEAD").trim(), receipt.revision);
          assert.equal(git("show", `:${tracked}`), douOnly);
          assert.equal(await readFile(path, "utf8"), combined);
        } else {
          const undone = await reopened.revert(receipt.revision, task);
          assert.equal(git("rev-parse", "HEAD").trim(), undone.revision);
          assert.equal(git("show", `HEAD:${tracked}`), initial);
          assert.equal(git("show", `:${tracked}`), initial);
          assert.equal((await reopened.note(name)).text, initial.replace(other, external));
          assert.equal((await reopened.revert(receipt.revision, task)).revision, undone.revision);
          assert.equal(git("rev-parse", "HEAD").trim(), undone.revision);
          assert.equal(await readFile(path, "utf8"), initial.replace(other, external));
        }
        if (scope) {
          assert.equal(git("show", `HEAD:${name}`), "outside selection\n");
          assert.equal(git("show", `:${name}`), "staged by editor\n");
          assert.equal(await readFile(join(repo, name), "utf8"), "working copy from editor\n");
        }
      }
    });
  }
}
