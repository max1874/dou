import { randomUUID } from "node:crypto";
import { closeSync, fsyncSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import type { MailDraftResult } from "./gmail.ts";
import type { LegacyReply, PresentedReply } from "../../src/plugins.ts";

type DraftState = "ready" | "review" | "sending" | "sent" | "cancelled" | "rejected" | "unknown";
export type SavedDraft = Pick<MailDraftResult, "account" | "draftId" | "to" | "subject" | "body">
  & Partial<MailDraftResult> & { savedAt: string; version?: string; state?: DraftState; literalPreview?: true; messageId?: string; reason?: string };

const question = "要发送这封邮件吗？你也可以稍后告诉我，或者取消。";

export function preview(draft: MailDraftResult) {
  const headers = [`发件人：${draft.from}`, `收件人：${draft.to}`];
  if (draft.cc) headers.push(`抄送：${draft.cc}`);
  headers.push(`主题：${draft.subject}`);
  return [question, headers.join("\n"), draft.body].join("\n\n");
}

export function decisionStatus(draft: SavedDraft) {
  switch (draft.state) {
    case "sent": return `「${draft.subject}」已发给 ${draft.to}。`;
    case "cancelled": return `已取消发送「${draft.subject}」。`;
    case "rejected": return `「${draft.subject}」没有发出。${draft.reason ?? "邮件服务拒绝了此次请求。"}`;
    case "sending":
    case "unknown": return `还不能确定「${draft.subject}」是否已发出。请先查看邮箱的「已发送」，我不会重复提交。`;
    default: return undefined;
  }
}

// A short answer belongs only to the exact preview immediately before it. After a change of
// subject the user can still name a draft, or explicitly refer to the only outstanding email.
function intent(text: string) {
  const line = text.trim().replace(/[。！!.]+$/u, "").trim();
  const short = /^(?:好(?:的)?|可以|确认|可以发(?:了|吧)?|发(?:出去)?吧|就按这版发|发送|send it|yes)$/iu.test(line) ? "send"
    : /^(?:取消|(?:先)?(?:别|不|不用|不要)发(?:了)?|算了|cancel|no)$/iu.test(line) ? "cancel" : undefined;
  if (short) return { verb: short, short: true, target: "" };
  const subjectFirst = /^(?:请|麻烦)?(?:帮我)?(?:把|将)?(?:这|那)封邮件[，, ]*(发送|发出去|发了|发|先别发|别发|不用发|不发|取消)(?:吧|了)?$/u.exec(line);
  if (subjectFirst) return { verb: subjectFirst[1]!.startsWith("发") ? "send" : "cancel", target: "", short: false };
  const directive = /^(?:请|麻烦|please\s+)?(?:帮我)?(?:确认|同意|现在|先|直接)?(取消发送|取消|不要发送|别发|发送|发出|发|send|cancel)\s*(.*?)\s*(?:吧|好了)?$/iu.exec(line);
  if (!directive) return;
  const verb = /^(?:取消|不要|别|cancel)/iu.test(directive[1]!) ? "cancel" : "send";
  const rest = directive[2]!.trim();
  if (/^(?:(?:这|那)(?:一)?封(?:电子)?邮件|这份草稿|邮件草稿|(?:this|the) (?:email|draft))$/iu.test(rest)) return { verb, target: "", short: false };
  const named = /^(?:邮件|草稿)?\s*(?:《([^》]+)》|「([^」]+)」|“([^”]+)”|"([^"]+)"|编号\s*([0-9a-f]{8}))(?:的(?:邮件|草稿))?$/iu.exec(rest);
  if (named) return { verb, short: false, target: named.slice(1).find(Boolean)!, version: named[5] };
  const recipient = /^(?:给\s*)?([^\s@]+@[^\s@]+?)(?:的邮件|的草稿)$/iu.exec(rest);
  if (recipient) return { verb, short: false, target: recipient[1]! };
}

// Every change reads the current file and replaces it synchronously. The reservation reaches
// disk before any provider call. Plugin reloads and simultaneous entrances share that journal.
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

  prepare(draft: MailDraftResult) {
    const version = randomUUID();
    this.put({ ...draft, savedAt: new Date().toISOString(), version, state: "review" });
    return () => {
      const current = this.find(draft.account, draft.draftId);
      if (current?.version !== version || current.state !== "review") throw new Error("这封草稿已发生变化，请查看最新内容。");
      this.put({ ...draft, savedAt: new Date().toISOString(), version, state: "ready", literalPreview: true });
      return version;
    };
  }

  match(text: string, at: number, previous?: string, legacy?: LegacyReply, anchor?: PresentedReply) {
    const request = intent(text);
    if (!request || (request.short && anchor?.earlier)) return;
    const all = this.all().filter(d => Date.parse(d.savedAt) <= at);
    if (!all.length) return;
    const pending = all.filter(d => !decisionStatus(d));
    const shown = anchor?.version && all.find(d => d.version === anchor.version);
    // A screen can outlive a revision or the upgrade from Markdown previews.
    // Its words may identify the email, but only its published version can authorize it.
    const stale = anchor?.version ? !shown : anchor?.text.startsWith(question + "\n\n发件人：") || (anchor?.earlier && !anchor.text);
    const adjacent = previous ?? (request.short ? legacy?.preview : undefined);
    const exact = pending.filter(d => d.state === "ready" && adjacent === preview(d as MailDraftResult));
    const receipt = previous && all.findLast(d => decisionStatus(d) === previous);
    let choices: SavedDraft[];
    if (request.target) {
      const target = request.target.toLowerCase();
      choices = all.filter(d => [d.subject, d.to, d.version?.slice(0, 8)].some(s => s?.toLowerCase() === target));
      if (!choices.length) return;
    } else if (shown) {
      choices = [shown];
    } else if (receipt && !request.short) {
      choices = [receipt];
    } else if (exact.length) {
      choices = exact;
    } else if (request.short && (!stale || !pending.length)) {
      return;
    } else {
      choices = pending.length ? pending : all.slice(-1);
    }
    if (choices.length !== 1) {
      const labels = choices.map(d => `「${d.subject}」 → ${d.to}${d.version ? "（编号 " + d.version.slice(0, 8) + "）" : ""}`);
      return { action: "draft-choice", args: { message: `你想${request.verb === "send" ? "发送" : "取消"}哪一封？请带上邮件主题或编号告诉我。\n` + labels.join("\n") } };
    }
    const d = choices[0]!;
    // Older apps replayed a failed message as newly typed text. Only a version named in
    // that text can distinguish the original draft from one created after the failure.
    const needsVersion = legacy && !decisionStatus(d) && (!d.version || request.version?.toLowerCase() !== d.version.slice(0, 8));
    if (needsVersion && d.state === "ready" && d.version) {
      return { action: "draft-choice", args: { message: preview(d as MailDraftResult) +
        `\n\n请回复「${request.verb === "send" ? "发送" : "取消"}编号 ${d.version.slice(0, 8)}」，确认这版草稿。` } };
    }
    // Someone can answer while the model is still preparing the preview. Queue a review in
    // that case: finishing the preview later must never turn that earlier message into consent.
    const action = needsVersion || (stale && !request.version && !decisionStatus(d)) ? "review-draft" : request.verb === "cancel" ? "cancel-draft"
      : !decisionStatus(d) && d.state !== "ready" ? "review-draft" : "send-draft";
    return { action, ...(action === "send-draft" ? { receipt: "draft-receipt" } : {}), args: {
      account: d.account, "draft-id": d.draftId, version: d.version ?? d.savedAt,
    } };
  }
}
