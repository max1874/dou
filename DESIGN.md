# Dou design

The macOS app's direction, as Max settled it. Mockups and references: `~/AI/Artifacts/Dou/UI/` (`06-B-改后.png` is the chosen one; `References/` holds the Grok Bot, Codex and DSH screenshots it learned from).

## Window (Max, 2026-11-19)

- Three panes, from Grok Bot, Codex and DeepSeek Harness, which Max named as the references ("like grok bot。deepseek harness。codex desktop 之类的 app"): a sidebar (conversations, running tasks, scheduled tasks, sync status), the conversation, and an inspector that shows what was clicked: a cited note at its line, a change with undo, a scheduled task, or a task's steps. On macOS this is `NavigationSplitView` with `inspector`, so the sidebar material, dark mode and hide/show come from the system.
- Option B, the Grok Bot look, chosen over a system-blue look and a monochrome ink look ("B 吧"), with two changes from Max: no avatars in the conversation list, and no bubble around Dou's replies; only Max's own messages sit in a bubble ("不需要加头像在对话上；ai 的回复也不需要气泡，我发送的需要气泡").
- Kept from B: Max's messages in a dark pill bubble; citations as outlined capsules under the answer; a centred event line for things Dou did ("已加定时任务 · …"); a change card with 查看 and 撤销; pill buttons, one dark primary per pane (试跑); a rounded composer at the bottom; a scheduled task in the inspector as Grok's routine pane (enabled switch, what it does, when, where it is sent, run history, 试跑, 删除).

## Dark mode (Max, 2026-11-19)

Max asked whether dark mode should avoid a pure black background. Apple's Dark Mode page does not ban black outright; it says to prefer the system background colours, which are dim greys rather than inversions of the light palette, to use semantic colours (`windowBackgroundColor`, label colours) instead of hard-coded values, and to keep text contrast at 4.5:1 or better, 7:1 for small text. So the app uses the system's semantic backgrounds and sidebar material, never a fixed near-black; the mockup's dark window was lifted from #161618 to about #1E1E1E to match (`07-深色-改前改后.png`).

## Sidebar & Topics (Max, 2026-11-23)

Dumping all 42 migrated scheduled jobs into the main sidebar turned it into a noisy wall of truncated lines ("现在这样 ui 好丑啊"). Max approved the v3 layout (`~/AI/Artifacts/Dou/UI/v3-topics/01-侧栏改前改后对比.png`, `02-Mail与定时任务视图.png`):

- **Persistent Topics, still one Dou**: top-right `+` in the sidebar creates a fixed Topic (like Grok Bot's `+`, starting with `Mail`). Topics are dedicated views/channels on the same single Dou (same `~/AI` and long-term memory, per-topic conversation feed and sliding context window, optional focus instructions), never throwaway chats or separate agents.
- **Calm sidebar**: the main area holds only `Dou` and user-created Topics (plus a transient "正在跑" strip only while tasks are active), leaving breathing room like Grok Bot.
- **Bottom utilities**: `定时任务` (with count) and `插件` (with count) live pinned above the connection status line. Selecting `定时任务` opens a dedicated scannable manager in the center pane (filterable by 全部 / 启用 / 已暂停 + search, clicking any job opens the existing `JobInspector`); selecting `插件` shows installed plugins and connected accounts (e.g., `Mail`'s connected mailboxes).

## App Icon (Max, 2026-11-24)

Replaced the legacy opaque-square `AppIcon.appiconset` (which macOS 26/27 put in a grey Liquid Glass bezel with square corners poking out) with a native `AppIcon.icon` on warm white (`04-图标改前改后对比.png`). Kept that white-background icon for now; Max rejected all three dark-Dock alternatives shown in `05-深色图标方案对比.png` (B1 graphite background, B2 charcoal tile + white circle badge, B3 fog-grey paper: "刚刚的 logo 还是暂时先这样吧，我看你出的几个版本都不太好"). Do not bring those variants back.

## coss.com/ui Design System & Full History (Max, 2026-11-24)

Max decided to migrate both `Dou.app` (keeping pure native SwiftUI, porting the exact `coss.com/ui` design tokens and component library in `CossUI.swift`) and `yourdou.com` to the `coss.com/ui` design system, and requested removing the 20-item upward scroll cap + adding a dedicated Chat History entry point:

- **Exact `coss.com/ui` tokens**: neutral ink (`#262626` / `#F5F5F5`), clean surface hierarchy (`#FFFFFF` / `#141414` background, `#FAFAFA` / `#101010` sidebar, `#FFFFFF` / `#191919` elevated cards), translucent alpha borders (`black 8%` / `white 7%`), subtle bottom `shadow-xs` + top highlight depth, `8px`–`10px` control radii, `CossFrame` double-bezel nested containers, `CossButtonStyle`, `CossBadge`, `CossKbd`, `CossSegmentedControl`, `CossSearchField`, `CossEmpty`, and `coss` `Composer`.
- **No silent `NO_ALERT` noise & clean scheduled rows**: silent-monitor `NO_ALERT` jobs are hidden from app feeds while running and after completion; scheduled reminders and tasks render with quiet left-aligned `🕐 定时提醒 / 定时任务 · HH:MM` eyebrows (no centered multi-line raw prompt dumps).
- **Full history pagination + `聊天记录` view**: `GET /v1/history` merges `memory/YYYY-MM-DD.jsonl` with live tasks/notices for infinite scroll-up loading in `ConversationView` and cross-day date-filtered full-text search in `HistoryView` (`⌘K` or sidebar `聊天记录`).
