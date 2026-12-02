# Dou: how the apps look

The record of what Max decided about the apps' look and of the design as it is built. Read it before changing a screen;
write each new verdict here with its date and his words.

## Verdicts

| Date | What Max said | What it decided |
| --- | --- | --- |
| 2026-12-02 | "不是这些小打小闹；先删除所有 UI 相关的代码；重新写" | The view layer of all three apps was deleted and rewritten, not repaired. |
| 2026-12-02 | "先从架构上避免同一套界面手抄三遍" | One source for colours, sizes and durations; one set of views for the Mac and the iPhone. |
| 2026-12-02 | "原生是底线" | SwiftUI on Apple platforms, Compose on Android. No web view, no cross-platform UI runtime. |
| 2026-12-02 | "直接删掉；按你的审美重新构建，重新写" | The earlier record (the Grok-like mockup v2, the rail, the 2026-11-30 decisions) no longer binds. The design below is the agent's own and is unjudged by Max until he has looked at it. |

Standing from before, in `AGENTS.md`: Dou is someone Max talks to, so there are no chats to start or switch and no
commands; a change lands on the Mac, the iPhone and Android together; every UI change is looked at as a picture, light
and dark, before Max sees it.

## Structure

```
design/tokens.json ── node scripts/tokens.ts ──┬─ DouKit/UI/Tokens.swift ─ DouKit/UI/*.swift ─┬─ Mac shell   (clients/mac)
                                               │   (conversation, composer, note, timetable)  └─ iPhone shell (clients/ios)
                                               └─ Tokens.kt ─ Compose views (clients/android)
```

Tokens hold only what is Dou's own. Everything else is the platform's: semantic colours, text styles, materials, bars.

## The design

| Part | What it is |
| --- | --- |
| Window | The conversation, and nothing else until asked. Mac: the system toolbar with Dou's face, 定时任务 and a search field; the timetable, a job or a note opens in the system inspector. iPhone and Android: they push over the conversation. |
| Dou's words | Reading text without a box: 15 pt on the Mac (scaled by ⌘+/⌘-), the body text style on phones. |
| Max's words | A quiet bubble on the right (`bubble`). |
| Sources | The quoted note line under a highlighter band (`marked`), the one colour in the conversation, with the note and line under it; pressing it opens the note at that line. |
| What Dou did | Secondary lines under the answer: what a change did, the notes changed with 撤销, web pages read. No cards, chips or outlines. |
| Time | Centred, small, only where the conversation picks up again: a new day, an hour of quiet, another entrance. |
| Composer | One rounded field floating over the foot, without a placeholder. Its button sends; while Dou works its other face stops. Pictures and files are pasted or dropped in. |
| 定时任务 | A list grouped by how often each comes; a job is a form: on or off, what and when, its runs, 试跑, 删除. |
| 插件 | A tab of Settings on the Mac that runs Dou. |
| Colour | None of Dou's own beyond the highlighter, `ok` and `danger`. What can be pressed is ink. |
| Motion | Six kinds in `Motion`, none bounces, Reduce Motion turns movement into a fade. |

## Checking a change

Mac: a Debug build with `DOU_CAPTURE=1` against `node scripts/dev-service.ts <port> <dir>` (`Capture.swift` lists the
switches). iPhone: the `Dou` simulator with `DOU_ADDRESS`, `DOU_TOKEN` and `DOU_SHOW` (`MainView.swift`). Look at the
whole screen, then each corner, in light and dark.
