# Dou design

The macOS app's direction, as Max settled it. Mockups and references: `~/AI/Artifacts/Dou/UI/` (`06-B-改后.png` is the chosen one; `References/` holds the Grok Bot, Codex and DSH screenshots it learned from).

## Clean slate (Max, 2026-12-02)

Asked what "重构这个 macos ios android app 的 UI" meant, and offered six visible fixes plus merging the three hand-copied view layers, Max answered: "不是这些小大小闹；先删除所有 UI 相关的代码；重新写" (explicit instruction). Every file that draws, lays out or navigates was deleted on all three platforms (about 10,000 lines; the last version is at `cd07bba`). What stayed is what the views stood on: the data and connection (`DouKit` without its views, the Android `Models`, `DouClient`, `Relay`, `Conversation`, `Account`), the Mac's role and Core hosting (`Model`, `PrimaryMac`), the wording, the app entry points and the capture harness. The sections below are the record of Max's verdicts, not a specification to rebuild from; his rejections still hold.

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

## 大刀阔斧 (Max, 2026-11-29)

The view layer rewritten to the redone A (`~/AI/Artifacts/Dou/UI/v12-重写/01-重写-改前改后.png`). This supersedes 划线's unboxed reply and quiet lines, the step and event lines, and the status line above the composer; the highlighted quote and the centred time lines stand.

- **Two columns, Dou on the right.** The conversation (700 pt column) and, 340 pt wide on the right, Dou himself: face with the online dot, his name, one line of state (在线 · 飞书已开, 在做：…, 连不上：…, or the re-pair link), 今天 (everything he took on or sent today, newest first, six then 还有 N 件; a row scrolls the conversation to it), 接下来 (the next five jobs; a row opens the job) and 全部定时任务. A note or job opened from anywhere takes his column until closed. The toolbar no longer carries his face. Default window 1120 × 800, minimum 860.
- **Both sides speak in bubbles.** Max's on the right in a darker grey, Dou's on the left, as wide as the text up to 580 pt, 15 pt. A scheduled message is a bubble under a small caption (its job's name and rule, late or 试跑), with no caption for a plain one-off reminder; a scheduled task always has one, and it opens what the job told Dou to do.
- **Under a bubble, only what backs it or what it changed.** The quoted lines, highlighted, in a soft card that opens the note; chips for what the change did ("✓ 已加定时任务 · 2026-11-29 21:08 · …", kept after review: nothing else confirms a schedule was read right), each note changed, 撤销 (with confirmation), the web pages read, 再试一次. How Dou got there (steps, time) is the bubble's tooltip, not a line. While he works, his bubble says what he is on.
- **Stop is the send button's other face.** With nothing typed while Dou works on something here, the composer's button is ■ (⌘.); with a draft, a quieter ■ stands beside 发送. While a note or job has Dou's column, a connection trouble shows in the toolbar.
- **Palette** neutral as Grok Bot and Muse: `#161616` page, `#1C1C1C` column, `#262626` Dou's bubble, `#3A3A3C` Max's, `#F2F2F2` / `#9B9B9B` text in dark; white, `#F6F6F7`, `#F0F0F2`, `#E3E3E8`, `#1D1D1F` / `#6E6E73` in light.

On the shipped rewrite (2026-11-30), Max boxed the composer's placeholder: "这三个字去掉吧"; the field is empty, with no words in it. Then "先这样吧": leave it here for now, recorded as a pause rather than approval of the rewrite (the taste skill's reading of such answers).

Later that day, three more (2026-11-30):

- **今天 lists what got done, not what was said.** Max, on the column repeating the conversation beside it: "这有什么意义". It now holds only what left something outside the conversation (a note changed, a job added, a background task finished), and is absent on a day with none.
- **A pasted or dropped file is sent, not its path.** A CleanShot image pasted on the MacBook arrived as `/Users/max/Library/…png 删`, a path that does not exist on the Mac mini where Dou runs. Images and files pasted or dropped into the composer show in it as attachments and travel as their bytes, and Dou takes them as he takes Feishu's. No attachment button on any platform: "直接粘贴 or 拖进去应该都可以 work；所有平台都应该这样".
- **The phones follow 大刀阔斧** ("全部跟上"): bubbles on both sides, the palette, the composer (no placeholder, stop as the send button's other face), only quotes and changes under a bubble; the right column's state, 今天 and 接下来 live behind Dou's face in the top-left.

On the result of those three, all platforms shipped: "感觉 UI 越来越丑", then "先对着一个 personal agent 的 ui 做到 pixel 级别的 copy 再自己做吧". Each round had added a grey box for each new piece of information (chips, cards, badges) and removed nothing. The next step is a pixel-level copy of one personal agent's real window (sizes, spacing, type, colour, measured from its own screenshots at known scale), keeping only Dou's own face, name and words; Dou's own changes come after that copy and are made against it.

The copy is of Grok Bot's window as xAI's design article draws it in HTML at 1024 × 768 (`~/AI/Artifacts/Dou/UI/v14-像素复刻/`, with every element's measured geometry and style in `Reference/grokbot-window-spec.json`). Its left column lists several Bots; Dou is one, so Max chose to copy the column with Dou as its only row ("first one", 2026-11-30) rather than drop it.

Max accepted the Mac copy ("ok") and then changed it the same afternoon: both side columns start put away, leaving only the conversation ("默认左右都收起来吧"); the left edge takes Codex's rail, an always-visible column of icons for Dou, 定时任务, 插件 and search with Max at its foot, beside which Grok's list opens ("左边可以参考 codex 的 UI"); the 插件 page takes the same new look ("这种 ui 也是"); and ⌘, opens 设置 ("cmd + , 记得做一下").

Later that day Max agreed to remove the extra list containing only Dou. The Mac keeps the rail and opens the right column on demand. Selecting a photo in the conversation opens that photo over the window on Mac and full-screen on the phones. As in Photos, it opens fitted, can be magnified to inspect a detail, and closes back onto the same conversation.

## Three visible fixes (Max, 2026-11-27)

Max boxed three places on the shipped Mac window in red ("你觉得这样没问题？") and, told what was wrong with each, said "改，三条一起改". This supersedes 划线's "bar of words" and the Topics tabs and 聊天记录 page of 2026-11-23; everything else in 划线 stands. Before and after: `~/AI/Artifacts/Dou/UI/v8-三处修改/`.

- **No tabs, one Dou.** `Dou | Mail | +` looked like browser tabs and invited a second conversation. The window's toolbar is the system's own (`.unified`, no title): Dou's face and name at the leading edge, which brings the conversation back. 频道 are no longer shown or created; the conversation shows everything said in any of them (`Conversation.everywhere`, as the phones already did), and a retry still goes back to its task's 频道.
- **Pages as toolbar icons.** 定时任务 and 插件 are toolbar toggles (calendar, puzzle piece) at the trailing edge, on while their page is shown. 聊天记录 is no longer a page: a fixed-width system search field after them (⌘F) searches everything said, and its results stand in for the conversation until it is cleared. SwiftUI's own `.searchable` was tried and took all the toolbar's free width, pushing the icons to the middle.
- **The time sits with what it labels.** No more hour in the left margin: as in Messages, a centred line ("今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15") stands above whatever was said first, on a new day, after an hour of quiet, or from another entrance. It replaces the day heading and the "飞书 · 09:40" line above a bubble.

On November 30 Max chose to specify a mailbox inside a channel for new-mail reminders. The Mac's mail plugin page and the phones' Dou profile open **新邮件提醒**, where a channel groups subscriptions and incoming senders and subjects. The main window still opens on the single conversation. Its ordinary requests and replies remain available there. Incoming mail stays in the channel that requested it.

On the shipped result, 2026-11-29: "都这都啥乱七八糟的". His screenshot was the bottom of the conversation after the Mac mini had been off for 43 hours: seven missed scheduled messages sent in the same second, run together under one time line, each with its own grey label ("⏱ 定时任务 ›" over "运行了 1 次命令 · 8.6 秒 ›", "⏱ 定时提醒"), "（晚了 13 小时）" glued to the text, and a status line quoting the raw instruction with nested brackets. The v8 captures had all been scrolled to a hand-picked exchange, never the bottom a window opens on.

Same evening, on the fixed window: "左右两边那么空是要干嘛呢", then "学一下几个 personal agent 的 ui". The 640 pt column sits centred in a window at least 1000 pt wide (1428 by default), so each side is empty for 180 to 400 pt, and Dou himself is a 24 pt face in the toolbar. Research in `~/AI/Artifacts/Dou/UI/v10-桌面agent/`: Grok Bot and Muse both fill the window in three columns, with the agent himself (face, state, what he did today, what is scheduled) in the right one; ChatGPT Work gave the right to its browser and squeezed the chat, and was panned for it.

Asked for versions ("你做几个版本给我看看"), Max saw four layouts (A right column for Dou, B narrow window, C both sides, D full-width bubbles; `~/AI/Artifacts/Dou/UI/v11-四个版本/01-四个版本.png`) and rejected them: "怎么感觉你白参考了，做出来了还是很丑" (2026-11-29). The agent's reading: they copied where the references put things, not how those things look; inside every version was the shipped inner look (rows of 12–13 pt grey meta lines, an unboxed reply, a flat grey log in the panel, text-symbol icons). A redone A with the references' look (bubbles for Dou too, one file chip instead of the change line, no step or event lines, panel rows with icon, title, detail and time, 15 pt text) is `02-A重做-对照GrokBot.png`. Max's answer was "大刀阔斧的重写呢": an instruction to rewrite in that direction rather than another round of patches, not an explicit pick; see 大刀阔斧.

## Skeleton, not skin (Max, 2026-11-27)

On the shipped 划线 conversation Max said "这 ui 感觉还是不对", and when asked whether that was the whole feel or particular places: "整体感觉". The agent's reading: five rounds (Grok B, coss A, C 在场, 划线) changed the skin while the skeleton stayed a web chat column centred in an empty window, under browser-like tabs (`Dou | Mail | +`) that suggest several chats. The next round compares skeletons, not palettes: `~/AI/Artifacts/Dou/UI/v6-骨架/`.

Max rejected all three skeletons in `01-三种骨架.png` (A 一个人: a narrow Messages-like window; B 一本记录: days in a sidebar; C 手边的东西: conversation beside the thing being discussed): "都不好" (explicit rejection, 2026-11-27). All three kept the 划线 inner look (same type, bubble, grey step lines, white page), so the skeleton was not shown to be the cause; the inner look is as likely.

Max then asked the agent to research on its own ("你自己多调研一下呢"). Research and one direction from it, 今天 (the home is today: Dou's one-line account of the day, the things it handled shown as objects, the day's talk folded inside, earlier days above): `~/AI/Artifacts/Dou/UI/v7-调研/` (`01-调研.png`, `02-方向-今天.png`, sources in its `README.md`). Awaiting Max's verdict.

## 划线 (Max, 2026-11-26)

This section is the **current visual source of truth**. It supersedes direction C's rail, centred day divider, grey quote box and flat schedule list, and the zinc palette; it keeps everything else below (only Max's messages in a bubble, no header portrait, the status line above the composer, the wording, the motion language, the icon, text zoom).

Max asked for the UI to be rewritten on the agent's own taste ("我希望依赖你的审美重写 DOU-Agent 的 UI"), was shown one direction instead of a board of three, and picked it explicitly ("cool go！"). Mockups and the before/after images: `~/AI/Artifacts/Dou/UI/v5-划线/` (`src/mock.html?s=mac|note|schedule|phone&dark=1`).

The reason for it: the shipped UI could be any AI chat app, and the one thing only Dou has, the line of Max's notes an answer came from, was drawn as a grey card. So the interface keeps **one mark, the highlighter**, and everything else is quiet type.

- **A source is the line, highlighted.** The quoted note line carries a soft yellow band behind each line of its text (`Marker`, a `TextRenderer`), with "来自你的笔记 · <note> · 第 N 行" under it, the note's name in ink. Clicking it opens the note, where the same line carries the same band. Yellow (`marked`) is used for nothing else.
- **A bar of words, not a rail of faces.** One 52 pt bar: Dou (with its small face and online dot) and each 频道 by name, then +, on the left; 定时任务, 聊天记录, 插件 on the right; the traffic lights on the same centre line. The rail's 聊天记录 and 定时任务 were two near-identical clock glyphs told apart only by tooltips.
- **The conversation is a dated record.** A day starts with a left-aligned heading (今天 / 昨天 / the date, then the date or weekday in grey, then a rule). The hour each thing was said, and 飞书 or 终端 when it came from there, hangs in the left margin when the window has room; without room the old "飞书 · 09:40" line above the bubble returns. Column 640 pt.
- **定时任务 is a timetable.** What still comes today sits first in a soft well; then every job under 每天 / 每周 / 每月 / 每年 / 到日子, the hour leading each row and aligned down the group, 提醒你 or 交给 Dou 做 at the end. No next-date column: the row says when.
- **Pages have a title, not a second bar.** 定时任务, 聊天记录 and 插件 start with their name at 22 pt in a 720 pt column.
- **The inspector is a panel of its own tint** (`sidePanel`), its title at the leading edge with a note's folder beside it. A note shows as it reads, not as it is typed (Markdown's marks left out, a table row as its cells), each line still under its line number in the file.
- **The composer** is one rounded field (18 pt) the width of the column; the send button exists only when there is something to send. Copying a reply is a button that shows under the pointer in the gap below the exchange.
- **Palette**: white page and warm greys (ink `#1C1B1A`, sub `#66635D`, faint `#76736D`, bubble `#F3F1ED`; dark page `#191817`, ink `#EDEBE7`), the highlighter `#FFEFA6` / dark `#524417`, and state colours only where a state needs one.

## Direction C 在场 (Max, 2026-11-24)

This section was the visual source of truth until 划线 above, and supersedes the sidebar, header, citation and change-card rules below, keeping their palette, typography scale, zoom, history and `NO_ALERT` rules.

- **A rail of faces, not a list** (`a3362e1`): a 76 pt rail holds Dou's portrait (online dot), one circle per Topic, a dashed `+`, and 聊天记录 / 定时任务 / 插件 at the bottom. Names, connection, Feishu and model name live in tooltips; a Topic's settings in its context menu.
- **Faces share one weight** (Max, 2026-11-24, on the first rail: "你有没有觉得有点不对"): a solid black Topic circle next to Dou's line-art portrait, and a thick ink ring around the selected face, were rejected. Every face is a white circle with a hairline and an ink line glyph; the selected one sits on a soft rounded tile (`c0539e3`, `11-Mac侧栏改前改后.png`).
- **No header bar over the conversation**: the column starts at the top. What Dou is doing elsewhere (background, another Topic, queued) and the 停止 button sit in one line just above the composer, and nothing shows when Dou is idle. The large portrait appears only in an empty thread (`Presence`).
- **Sources are the quoted line**: each citation shows the note line itself (Markdown stripped) with "来自你的笔记 · <note> · 第 N 行"; two show, the rest behind "还有 N 处出处"; clicking opens the note at that line.
- **What Dou did is a quiet line**: events and changes are left-aligned grey lines with a small mark, and 查看 / 撤销 as underlined words; the commit hash is in the tooltip.
- **yourdou.com**: centered portrait, the name "Dou", one plain sentence, the GitHub button, then a real exchange with its quoted source as the proof; no slogan (`077ef30`).
- **Phones** (`0cd4908` iPhone, `b1b1ff3` Android): no title; Dou's face in the top-left holds the connection and the background tasks, the schedule sits top-right; the same status line above the composer, quoted sources and quiet change lines; dark surfaces `#161616` on every platform.
- Max's reply after seeing the shipped Mac app and site was "ok", taken as the go-ahead for the phones rather than an explicit visual verdict (2026-11-24).

## Complexity stays with the system (Max, 2026-11-24)

Max's principle: "复杂应该留给我们系统，不要留给用户，用户体验至高无上", with eight tests: what the system can decide is not left to the user; what is useless right now does not appear; what can be done for the user is done; the same thing is the same everywhere; a press answers and can be taken back; nothing interrupts what the user is doing; frequent things are easy and things that lose data are hard to hit; the interface explains itself. The audit applied them on every platform:

- **No save, refresh or re-detect buttons.** A Topic's settings save themselves (700 ms after typing stops, "已保存" shown); lists refresh on their own; a local Dou or a pairing is found by polling every 3 s.
- **Nothing that has nothing to say.** No ＋ in the composer (it did nothing), no internal ids, counts, provider badges or capability lists; the schedule filter shows only when something is paused; "已加载全部历史记录" never shows.
- **One word per thing.** A Topic is a 频道 on every screen; the primary Mac is 主 Mac (never "Mac mini" or "Host"); a job either 提醒你 or is 交给 Dou 做.
- **Failures are said in Max's words and can be retried.** Model, network and API errors map to plain Chinese at the boundary that knows the cause; an unfinished task offers 再试一次; a failed send puts the draft back.
- **Losing things asks first.** 撤销 a change, 断开与主 Mac 的连接 and 删除这个频道 each confirm once; an undone change reads "已撤销对 X 的改动".
- **Second pass, with Gemini as adviser** (`~/AI/Artifacts/Dou/UI/complexity-audit/gemini-ux.md`): the same words on every platform (配对链接 / 配对码, 断开与主 Mac 的连接 instead of 忘记 Dou, 连接其他设备…, 出处 for notes and 网页来源 for the web, 已启用 / 已暂停, 已连接 / 需要授权, 在后台做, 13.7 秒, plugins by their Chinese title); a pairing Dou no longer accepts stops reconnecting and offers 重新配对; a pairing link is tried before it replaces anything; a note opened offline opens itself when the connection returns; presses that wait say so (正在停止, 正在撤销, 正在试跑) and a switch moves at once; failures close and clear when the connection comes back; the Mac history page loads past its first 100; the phones stop background tasks; the service's errors, Gmail's sign-in page and plugin set-up errors are Chinese, with the technical reason in the log. Gemini's three larger proposals (schedules not tied to Feishu, 频道 that route themselves, finding the primary Mac on the home network) change Dou's shape and wait for Max.

## Motion (Max, 2026-11-24)

Max's standard: motion at Apple's level of care, found by state change rather than by component (anything that appears, leaves, moves, resizes, changes content, icon or number, is pressed, hovered, loads, finishes or fails), each one asking whether the change explains itself. Motion explains where something came from and went, never decorates; one language for the whole project; fast, light and quiet, faster for things done often; follows the hand and can be interrupted; costs no frames in long content; no shake, flash, reflow or overflow; honours Reduce Motion; holds on phones, narrow and wide windows, light and dark. Gemini advised on the language (`~/AI/Artifacts/Dou/UI/motion/gemini-motion.md`).

Six kinds, named in code as `Motion` (Apple: `DouKit/Motion.swift`; Android: `Motion.kt`; site: CSS custom properties). Springs never bounce (Compose `dampingRatio = 1`, stiffness `(2π/T)²`, so the platforms feel the same):

| Kind | For | Apple | Compose | CSS | Reduce Motion |
| --- | --- | --- | --- | --- | --- |
| `press` | hover, press, enabled | `easeOut 0.12` | `tween(120)` | `120ms cubic-bezier(.2,0,0,1)` | same (colour only) |
| `swap` | icon, word, number, status replaced in place | `spring 0.18` + `contentTransition` | `spring(1, 1200)` / `AnimatedContent` fade | `160ms` | same (fade) |
| `presence` | status line, error, loaded image arriving or leaving | `spring 0.24`, fade + 6 pt offset from its own edge | `spring(1, 700)`, fade + expand from its edge | `220ms` | fade `0.12` |
| `expand` | a fold opening and pushing what is below | `spring 0.26`, content fades in 4 pt under its header, chevron on the same spring | `spring(1, 600)` for both chevron and `AnimatedVisibility` | `240ms` | fade `0.12` |
| `panel` | a pane at the window's edge, a pushed screen | `spring 0.30`, slides from its edge | `spring(1, 450)` | `280ms` | fade `0.12` |
| `slide` | a selection moving to another option | `spring 0.22`, one shared thumb (`matchedGeometryEffect`) | `spring(1, 800)` | — | fade `0.12` |

The one loop is the dot breathing while Dou works (`breathing()`: opacity 0.3 ↔ 0.9, 0.8 s each way, still at 0.75 under Reduce Motion). Copy success shows as the icon swapping to a check (phones also tap the haptic).

What never animates: streamed reply text (it already moves as it arrives), history pages loading, search results, font zoom, the composer growing as Max types, window resizing, and switching between Dou, a 频道 and the bottom utilities (frequent, so instant, as in Mail). Animations are scoped to the view that changes, never put on the conversation's column, since the Mac conversation is an eager stack.

## coss.com/ui Design System, Option A Restraint, Full History & Typography (Max, 2026-11-24)

This section was the visual source of truth until direction C and supersedes the 2026-11-19 surface palette, outlined-citation-border, and sidebar-schedule rules above (while retaining the three-pane split, no avatars in the conversation, user-only message bubble, and inspector structure).

Max decided to migrate both `Dou.app` (keeping pure native SwiftUI, porting the `coss.com/ui` design tokens and controls in `CossUI.swift`) and `yourdou.com` to the `coss.com/ui` design system, remove the 20-item upward scroll cap, add a dedicated Chat History entry point, and upgrade default typography to Chinese desktop/web standards:

- **Restrained borderless `coss.com/ui` (Option A, `abda2c6`)**: Max rejected the first over-boxed `CossFrame` double-bezel pass ("怎么感觉用了这套 UI 后更丑了" → "方案 A 看看"). Keep `coss.com/ui` neutral zinc surfaces (`#FFFFFF` / `#141414` canvas, `#FAFAFA` / `#101010` sidebar, `#262626` / `#F5F5F5` ink, subtle `black 8%` / `white 7%` borders) and crisp `CossButtonStyle` / `CossBadge` / `CossKbd` / `CossSegmentedControl` / `CossSearchField` controls, **without** double-bezel box-in-box nesting. Keep sidebar selection borderless, `Composer` as a single-row pill, user prompt bubbles and citation pills borderless, `ChangeCard` as one flat surface, and `yourdou.com` as an open single-column hero.
- **Chinese desktop & web typography + persistent zoom (`7f89c49`)**: Max asked "是不是默认字体太小了，业界标准是什么" and approved the upgrade ("好"). `Dou.app` uses `.douFont(...)` driven by `douScale` (`0.85x–1.35x`, persisted in `UserDefaults` `"dou.textScale"`, shortcuts `⌘=` / `⌘-` / `⌘0`): `15.5 pt` conversation body / user bubble / composer / history body (column width `720`), `15 pt` bar and section titles, `14 pt` sidebar rows and schedule titles (sidebar `276`), `13 pt` secondary previews and controls, `12 pt` meta/timestamp floor (no `11–11.5 pt` Chinese text). `yourdou.com` uses `16px` base body (`17.5px` lead, `22px` h2, `16px/15px` features, `15px` specs, `15.5px` privacy prose).
- **No silent `NO_ALERT` noise & clean scheduled rows (`a319430`)**: silent-monitor `NO_ALERT` jobs are hidden from app feeds while running and after completion; scheduled reminders and tasks render with quiet left-aligned `🕐 定时提醒 / 定时任务 · HH:MM` eyebrows (no centered multi-line raw prompt dumps).
- **Option A judged not good enough (Max, 2026-11-24)**: right after it shipped, Max asked to re-do the UI on every platform and `yourdou.com` ("我感觉 agy 审美差点意思"). Three new directions are in `~/AI/Artifacts/Dou/UI/v4-directions/` (`01-三个方向总览.png`): A 纸与墨 (warm paper; Dou speaks in Songti, quoted note lines in Kaiti as margin notes), B 仪器 (warm near-black; a rail of what Dou read, wrote and committed beside each answer), C 在场 (white; Dou's portrait and what Dou is doing now head the conversation). Max's reply: C is "还行" (lukewarm, not yet a pick); the large portrait block above an ongoing conversation is unnecessary ("对话的时候顶部的…是不是没必要"); and "一个人，永远只有一个 Dou。" as a website headline is tacky ("这句话好土"): it stays the product's internal principle, never marketing copy. Follow-ups for C (header: slim bar / no bar with status above the composer / portrait only on an empty Topic; three site headlines) are in `05-C-对话顶部三种.png` and `06-C-官网标题三种.png`. Max picked headline 3, the name alone with one plain sentence under it, carried by a real answer and its quoted source line below (explicit pick, 2026-11-24); `yourdou.com` shipped that way in `077ef30`. He did not choose a conversation header; the agent went with its recommendation, no header bar at all, what Dou is doing shown just above the composer, and the large portrait kept only for an empty Topic (variants 2 + 3).
- **Full history pagination + `聊天记录` view (`ec60054`, `d54cf17`)**: `GET /v1/history` merges `memory/YYYY-MM-DD.jsonl` with live tasks/notices for infinite scroll-up loading in `ConversationView` and cross-day date-filtered full-text search in `HistoryView` (`⌘K` or sidebar `聊天记录`, preloaded on connect for instant open).
