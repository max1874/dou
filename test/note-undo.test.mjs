import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { executeFsTool } from "../packages/dou-sdk/fs.ts";
import { Workspace, taskCommitSubject } from "../src/workspace.ts";

for (const scope of ["", "Selected"]) {
  test(`note undo in ${scope || "the Git root"} reverses only Dou's commit and leaves a later edit alone`, async t => {
    const repo = await mkdtemp(join(tmpdir(), "dou-note-undo-"));
    t.after(() => rm(repo, { recursive: true, force: true }));
    const notes = join(repo, scope);
    const name = "行程.md";
    const path = join(notes, name);
    const tracked = join(scope, name);
    const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" });
    git("init", "--quiet");
    await mkdir(notes, { recursive: true });
    const initial = Array.from({ length: 12 }, (_, i) => `第 ${i + 1} 行`).join("\n") + "\n";
    const saved = initial.replace("第 1 行", "会合点 🚉");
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
    const task = { id: 1, status: "已完成", prompt: "记下会合点" };
    const ctx = {
      cwd: notes, readPaths: new Set(), protectedFiles: new Set(),
      beforeFileWrite: (file, content) => ws.beforeNoteWrite(file, content),
    };
    await executeFsTool("read", { path: name }, ctx);
    await executeFsTool("edit", { path: name, old_text: "第 1 行", new_text: "会合点 🚉" }, ctx);
    task.changes = (await ws.reconcile(baseline, [], [name])).changes;
    assert.deepEqual(task.changes, [name]);
    const receipt = await ws.commit(task.changes, taskCommitSubject(task), task.prompt);
    assert.equal(git("rev-parse", "HEAD").trim(), receipt.revision);
    assert.equal(git("show", `HEAD:${tracked}`), saved);
    assert.equal(git("show", `:${tracked}`), saved);

    // An edit made since is the owner's: the undo refuses and leaves both the file and the history as they are.
    const edited = saved + "编辑器批注 ✍️\n";
    await writeFile(path, edited);
    await assert.rejects(ws.revert(receipt.revision, task), /同一处又改过/);
    assert.equal(git("rev-parse", "HEAD").trim(), receipt.revision);
    assert.equal(await readFile(path, "utf8"), edited);

    await writeFile(path, saved);
    const undone = await ws.revert(receipt.revision, task);
    assert.equal(git("rev-parse", "HEAD").trim(), undone.revision);
    assert.equal(git("show", `HEAD:${tracked}`), initial);
    assert.equal(git("show", `:${tracked}`), initial);
    assert.equal(await readFile(path, "utf8"), initial);
    if (scope) {
      assert.equal(git("show", `HEAD:${name}`), "outside selection\n");
      assert.equal(git("show", `:${name}`), "staged by editor\n");
      assert.equal(await readFile(join(repo, name), "utf8"), "working copy from editor\n");
    }
  });
}
