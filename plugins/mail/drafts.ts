import { randomUUID } from "node:crypto";
import { closeSync, fsyncSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import type { MailDraftResult } from "./gmail.ts";

export type SavedDraft = MailDraftResult & {
  version: string;
  state: "ready" | "sending" | "sent" | "unknown" | "cancelled";
  savedAt: string;
};

export function preview(draft: MailDraftResult) {
  const headers = [`发件人：${draft.from}`, `收件人：${draft.to}`];
  if (draft.cc) headers.push(`抄送：${draft.cc}`);
  headers.push(`主题：${draft.subject}`);
  return ["要发送这封邮件吗？你也可以稍后告诉我，或者取消。", headers.join("\n"), draft.body].join("\n\n");
}

export function decisionStatus(draft: SavedDraft) {
  switch (draft.state) {
    case "sent": return `「${draft.subject}」已发给 ${draft.to}。`;
    case "cancelled": return `已取消发送「${draft.subject}」。`;
    case "sending":
    case "unknown": return `没能确认「${draft.subject}」是否已发出，请先看看邮箱的「已发送」。我不会再提交一次。`;
  }
}

const yes = /^(?:好(?:的)?|可以|确认|可以发(?:了|吧)?|发(?:出去)?吧|就按这版发|发送|send it|yes)$/iu;
const no = /^(?:取消|(?:先)?(?:别|不|不用|不要)发(?:了)?|算了|cancel|no)$/iu;

// The journal of drafts Dou proposed, one record per draft. Every change replaces the file synchronously, so a draft is
// marked as sending on disk before any provider call and a restart can never submit it twice.
export class Drafts {
  readonly file: string;
  constructor(file: string) { this.file = file; }

  all(): SavedDraft[] {
    try {
      const rows = JSON.parse(readFileSync(this.file, "utf8"));
      if (!Array.isArray(rows)) throw new Error("邮件草稿记录格式不对");
      return rows;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
      throw error;
    }
  }

  find(account: string, id: string) {
    return this.all().find(d => d.account === account && d.draftId === id);
  }

  put(draft: SavedDraft) {
    const rows = this.all().filter(d => d.account !== draft.account || d.draftId !== draft.draftId);
    const temp = this.file + "." + randomUUID() + ".tmp";
    const fd = openSync(temp, "wx", 0o600);
    try {
      writeFileSync(fd, JSON.stringify([...rows, draft]) + "\n");
      fsyncSync(fd);
    } finally { closeSync(fd); }
    renameSync(temp, this.file);
    const directory = openSync(dirname(this.file), "r");
    try { fsyncSync(directory); } finally { closeSync(directory); }
  }

  // A new version for each wording, so a yes given to one preview never sends a later revision.
  propose(draft: MailDraftResult) {
    const version = randomUUID();
    this.put({ ...draft, version, state: "ready", savedAt: new Date().toISOString() });
    return version;
  }

  // A bare yes or no to the preview of `version`, which the Core found to be the last thing said in that topic.
  match(text: string, version: string) {
    const line = text.trim().replace(/[。！!.]+$/u, "").trim();
    const action = yes.test(line) ? "send-draft" : no.test(line) ? "cancel-draft" : undefined;
    if (!action) return;
    const draft = this.all().find(d => d.version === version && d.state === "ready");
    if (draft) return { action, args: { account: draft.account, "draft-id": draft.draftId, version } };
  }
}
