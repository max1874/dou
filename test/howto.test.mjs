import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { pickedKinds } from "../src/consolidation.ts";
import { Trace } from "../src/trace.ts";

test("a kind without a note needs a second time, and a path outside Howto/ is no note", () => {
  assert.deepEqual(pickedKinds(`Here: {"kinds":[
    {"name":"once","note":"","tasks":[1]},
    {"name":"elsewhere","note":"Me/../secret.md","tasks":[2]},
    {"name":"twice","note":"","tasks":[3,4,4,"5"]},
    {"name":"known","note":"Howto/known.md","tasks":[6]},
    {"name":"third","note":"Howto/third.md","tasks":[7]}]}`), [
    { name: "twice", note: "", tasks: [3, 4] },
    { name: "known", note: "Howto/known.md", tasks: [6] },
  ]);
  assert.deepEqual(pickedKinds(`{"kinds":[]}`), []);
  assert.throws(() => pickedKinds("nothing"));
});

test("a record is told in pages that leave no call out, and scheduled work is not among what was asked", () => {
  const state = mkdtempSync(join(tmpdir(), "dou-trace-"));
  try {
    const trace = new Trace(state);
    for (let call = 1; call <= 20; call++) trace.write({ task: 7, kind: "tool", name: "exec", ms: call * 1_000, arguments: "{}", result: `<${call}>` + "字".repeat(3_000) });
    trace.write({ task: 7, kind: "end", entrance: "app", status: "已完成", ms: 210_000, prompt: "add a song" });
    trace.write({ task: 7, kind: "outcome", result: "没办成", why: "not there" });
    trace.write({ task: 8, kind: "end", entrance: "schedule", status: "已完成", ms: 1_000, prompt: "add a song at night" });

    const asked = trace.review({ words: "SONG" });
    assert.match(asked, /^- #7 .*20 次调用，已完成，没办成：not there$/u);

    for (let task = 100; task < 400; task++) trace.write({ task, kind: "end", entrance: "app", status: "已完成", ms: 1_000, prompt: "字".repeat(150) });
    const all = trace.review({ words: "" });
    assert.ok(Buffer.byteLength(all) < 32 << 10);
    assert.equal(all.split("\n").length - 1 + Number(/更早的 (\d+) 件/u.exec(all)?.[1]), 301);

    const seen = [];
    for (let from = "1"; from;) {
      const page = trace.review({ task: "7", from });
      assert.ok(Buffer.byteLength(page) < 32 << 10);
      seen.push(...[...page.matchAll(/<(\d+)>/gu)].map(([, call]) => Number(call)));
      from = /--from (\d+)$/u.exec(page)?.[1];
    }
    assert.deepEqual(seen, Array.from({ length: 20 }, (_, index) => index + 1));

    // A task that went on across an update.
    const older = new Trace(state, 1), newer = new Trace(state, 2);
    older.write({ task: 9, kind: "tool", name: "read", ms: 1, arguments: "{}", result: "no link" });
    newer.write({ task: 9, kind: "tool", name: "read", ms: 1, arguments: "{}", result: "link" });
    newer.write({ task: 9, kind: "end", entrance: "app", status: "已完成", ms: 2, prompt: "the link" });
    assert.deepEqual(newer.review({ task: "9" }).match(/^## .*$/gmu).map(line => line.endsWith("，更新前")), [true, false]);
  } finally {
    rmSync(state, { recursive: true });
  }
});
