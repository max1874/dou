import assert from "node:assert/strict";
import test from "node:test";
import { htmlToSafeText } from "../plugins/mail/sanitize.ts";

test("a page styled like a TestFlight invitation keeps its words and its link", () => {
  const { text, hidden } = htmlToSafeText(`<body style="background-color:#ffffff"><table><tr><td style="background-color:#0070c9">
    <a href="https://example.com/v1/invite?ct=1&amp;p=2" style="color:#ffffff">View</a></td></tr></table></body>`);
  assert.equal(text, "View <https://example.com/v1/invite?ct=1&p=2>");
  assert.equal(hidden, 0);
});

test("text nobody would see is left out and counted", () => {
  for (const html of [
    `<div style="display:none"><div>a</div>SECRET</div>shown`,
    `<div title=" style='color:red'" style="display:none">SECRET</div>shown`,
    `<div style="background:#f6f6f6"><p style="color:#f6f6f6">SECRET</p>shown</div>`,
    `<div style="max-height:0;overflow:hidden">SECRET</div>shown`,
    `<div style="font-size:0px">SECRET<span style="font-size:13px">shown</span></div>`,
  ]) {
    const { text, hidden } = htmlToSafeText(html);
    assert.equal(text, "shown", html);
    assert.ok(hidden >= 6, html);
  }
});
