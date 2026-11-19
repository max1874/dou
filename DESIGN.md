# Dou design

The macOS app's direction, as Max settled it. Mockups and references: `~/AI/Artifacts/Dou/UI/` (`06-B-改后.png` is the chosen one; `References/` holds the Grok Bot, Codex and DSH screenshots it learned from).

## Window (Max, 2026-11-19)

- Three panes, from Grok Bot, Codex and DeepSeek Harness, which Max named as the references ("like grok bot。deepseek harness。codex desktop 之类的 app"): a sidebar (conversations, running tasks, scheduled tasks, sync status), the conversation, and an inspector that shows what was clicked: a cited note at its line, a change with undo, a scheduled task, or a task's steps. On macOS this is `NavigationSplitView` with `inspector`, so the sidebar material, dark mode and hide/show come from the system.
- Option B, the Grok Bot look, chosen over a system-blue look and a monochrome ink look ("B 吧"), with two changes from Max: no avatars in the conversation list, and no bubble around Dou's replies; only Max's own messages sit in a bubble ("不需要加头像在对话上；ai 的回复也不需要气泡，我发送的需要气泡").
- Kept from B: Max's messages in a dark pill bubble; citations as outlined capsules under the answer; a centred event line for things Dou did ("已加定时任务 · …"); a change card with 查看 and 撤销; pill buttons, one dark primary per pane (试跑); a rounded composer at the bottom; a scheduled task in the inspector as Grok's routine pane (enabled switch, what it does, when, where it is sent, run history, 试跑, 删除).
