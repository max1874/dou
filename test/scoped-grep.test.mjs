import assert from "node:assert/strict";
import fs, { mkdir, mkdtemp, readdir, realpath, rm, symlink, writeFile } from "node:fs/promises";
import { syncBuiltinESMExports } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import test from "node:test";
import { executeFsTool } from "../packages/dou-sdk/fs.ts";

test("scoped grep returns only the selected file or subtree, in note and line order", async t => {
  const cwd = await mkdtemp(join(tmpdir(), "dou-scoped-grep-"));
  t.after(() => rm(cwd, { recursive: true, force: true }));
  const context = { cwd, readPaths: new Set(), protectedFiles: new Set() };

  // Expected depth-first order: the contents of Board precede its sibling Board.md.
  // Board contains exactly 80 hits. Its parent crosses the display limit.
  const visible = [
    ["Coves/Board/01.MD", 19], ["Coves/Board/Deep/Day.txt", 61],
    ["Coves/Board.md", 2], ["Coves/Boards/Day.md", 3], ["Coves/Other.txt", 11],
    ["Coves/Pier Notes/ Morning.md", 1], ["Coveside/Day.md", 4], ["Root.md", 1],
  ];
  const ignored = ["Coves/.draft.md", "Coves/.old/Day.md", "Coves/Board/ArtIfacts/Day.md",
    "Coves/Board/Shelf.NoIndex/Day.md", "Coves/Board/map.png"];
  const allHits = [];
  for (const [path, count] of [...visible, ...ignored.map(path => [path, 1])]) {
    const lines = ["earlier entry"];
    for (let i = 1; i <= count; i++) {
      const text = `dock [${i % 2 ? "C17" : "c17"}] entry ${i}`;
      lines.push("  " + text, "unrelated");
      if (!ignored.includes(path)) allHits.push({ path, line: `${path}:${2 * i}: ${text}` });
    }
    await mkdir(join(cwd, dirname(path)), { recursive: true });
    await writeFile(join(cwd, path), lines.join("\n"));
  }
  await symlink("Board", join(cwd, "Coves/Shortcut"), "dir");

  const scopes = new Set(["", "/", "Coves///", "Coves/Board/", "coves", "Coves/board", "Cove",
    "Coves/Shortcut", "Coves/Shortcut/01.MD", "Coves/Missing", "./Coves", "Coves//Board", "Coves/../Coves", ...ignored]);
  for (const [path] of visible) {
    for (let part = path; part !== "."; part = dirname(part)) scopes.add(part);
  }
  for (const under of scopes) {
    const prefix = under.replace(/\/+$/u, "");
    const lines = allHits.filter(hit => !prefix || hit.path === prefix || hit.path.startsWith(prefix + "/")).map(hit => hit.line);
    const expected = lines.length <= 80 ? { matches: lines } : {
      matches: [...lines.slice(0, 20), `… (${lines.length - 80} middle matches omitted; showing first 20 and newest 60)`, ...lines.slice(-60)],
      total_matches: lines.length, more: true,
    };
    assert.deepEqual(await executeFsTool("grep", { phrase: "  [C17]  ", under }, context), expected, `under=${JSON.stringify(under)}`);
  }

  const root = await realpath(cwd);
  for (const under of ["Coves/Board/01.MD", "Coves/Board"]) {
    const original = fs.readdir;
    const guarded = t.mock.method(fs, "readdir", (path, ...args) => {
      const dir = relative(root, path);
      assert.ok(!dir || under.startsWith(dir + "/") || dir === under || dir.startsWith(under + "/"),
        `grep under ${under} enumerated unrelated directory ${dir}`);
      return original(path, ...args);
    });
    try {
      syncBuiltinESMExports();
      assert.equal(readdir, guarded);
      await executeFsTool("grep", { phrase: "[C17]", under }, context);
    } finally {
      guarded.mock.restore();
      syncBuiltinESMExports();
    }
  }
});
