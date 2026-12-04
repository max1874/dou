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
| 2026-12-02 | "你的审美就这样吗" (Mac Settings: two tabs, grey grouped boxes, a stepper for text size) | Rejected. Settings is one page: Dou's face and state, then plain parts and rows. |
| 2026-12-02 | "这么 old school" (iPhone connection page, a system grouped form carried over) | Rejected. It is Dou's page: face, state, one inked action only while unpaired. |
| 2026-12-02 | "感觉也有点丑" (Mac timetable: a rule above and below every row, a job listed twice, ragged times, chevrons) | Rejected. One list ordered by what comes next, two lines a row, no rules or chevrons. |
| 2026-12-02 | "不一定只有这两屏" | A fault found on one screen is looked for on every screen of its kind. No page beside the conversation is a system grouped form. |
| 2026-12-02 | "把一个使用频率不高的功能放到这样的地方我觉得不是好的设计实践，你看过 apple 出的 apple design 吗" (Mac: a search field in the centre of the toolbar) | Rejected. Search is rare: at rest it is a magnifier beside the clock at the trailing edge, where the HIG keeps a Mac's search, and opens into its field there. A control's place follows how often it is used, and is checked against the HIG page for it before it is drawn. |
| 2026-12-02 | "简直低级到不能再低级的错误" (Mac: with the panel open the clock was gone and a cross in the window's corner closed it) | Rejected. What opens a thing closes it, from the same place: the clock stays in the toolbar and toggles the panel, as the HIG's trailing-edge inspector button does. No close cross on a Mac panel. |
| 2026-12-02 | "我感觉 cmd + , 页 and 左边没有一栏竖着的 icon 页都不是很好", then of the built prototype "这次感觉不错" | The Mac window has a rail down its leading edge: Dou's face, 对话, 定时任务, 搜索, and 设置 at the foot; each is a page of the one window, and ⌘, goes to the 设置 page instead of opening a window. An explicit pick of the direction; the 设置 page's own layout is still the agent's and still to be reworked. |
| 2026-12-02 | "你这样太抽象了，我没办法回答" (three ASCII layouts in a question) | A choice of look is put to Max as real screens, never as a sketch or a description. |
| 2026-12-02 | "太宽了" (the installed rail, 84 points, a full-height band wide enough to hold the window's three buttons) | Rejected. The rail is a 48-point panel floating at the leading edge, starting below the window's buttons instead of containing them. |
| 2026-12-02 | "这种长条单独的不好看 而且圆角矩形的使用应该是有讲究的；apple design again" (the 48-point floating strip), then "C" of three built options (the strip, the system sidebar with labels, icons with no panel) | The strip is rejected; an explicit pick of the icons with nothing behind them. A drawn panel needs a reason and corners concentric with what holds it (HIG, Toolbars); where the system has the component (a sidebar), it is the system's or it is not there. |
| 2026-12-02 | "感觉我们缺了一丝精致感" (the Mac's rail icons beside another app's rail: thin 17-point outlines 6 points apart, the chosen one the same outline on a 36 by 34 block) | The rail's icons are one 18-point medium weight on one 40-point square with a continuous 12-point corner, 8 points apart; the chosen one is filled in and darker, and the pointer over another shows its square. The agent's fix, not yet judged by Max. |
| 2026-12-02 | "我说的是 icon 形状本身", then of a sheet of the system's symbols beside a drawn set: "系统图标是给所有 app 通用的 所以才无聊；这也是我们app的设计规范的一部分" | Dou draws its own icons; a system symbol is not used where one of Dou's exists, and new icons join the set instead of reaching for a symbol. The set is `Icon` in DouKit: a 24-unit grid, one round-ended line a twelfth of the icon's size, the filled form the same outline closed up. The rule is Max's; the four shapes drawn so far (对话, 定时任务, 搜索, 设置) are the agent's and not yet judged one by one. |
| 2026-12-03 | "https://grok.com/product/build 学一下这种 图标 风格" | The set is redrawn in that hand, with shapes of Dou's own: the 24-unit grid filled almost to its edge, one 2-unit line that ends square and turns sharp, a large soft corner where a thing has a body, inner or riding parts solid, and one form whether chosen or not (the rail's ground and ink say which is chosen). This replaces the round-ended line and the filled chosen form of the day before. A pointer to a style to learn, not yet a verdict on the four shapes drawn from it. |
| 2026-12-03 | "和原来的没什么区别感觉" (the same four shapes with square line ends and sharp turns) | Rejected: a line's end is invisible at 22pt. What makes that set its own is the shape: a soft body holding solid parts. Redrawn so: 对话 a bubble with two eyes, 定时任务 a soft square with a solid elbow for hands, 设置 a soft square with two switches set opposite ways, 搜索 the lens. Learning a style means finding what shows at the size it is used, and proving the change in a before/after at that size. |
| 2026-12-03 | "我感觉之前的 session 理解不到位", with the Grok Build app's installer | The previous reading (bodies with eyes and switches, 22 pt, one form) was a guess from the website and is dropped. The installer holds the real library (kept as a reference, never copied: `~/Projects/open-refer/uiux-refer/grok-build-desktop`): a 16-unit grid, one round 1.25-unit line, icons as large as the text beside them, plain shapes with nothing added inside, and every icon in an outline and a filled twin, filled for what is chosen or done. Dou's set is redrawn by that measure in shapes of its own, and every system symbol in the Mac and iPhone apps is replaced. Max said "图标先": the rest of that app's look is not yet taken. |
| 2026-12-03 | "这个感觉有点丑" (对话: a circle with a pointed tail stuck on at the lower left), then of the tail-less bubble with its lower-left corner squared beside the magnifier: "一边左 一边右 感觉有点难受" | 对话 is a circle with one squared corner, no tail, and that corner is at the lower right, the way the magnifier's handle points. Icons that sit together lean one way: what sticks out of a shape goes to the lower right. |
| 2026-12-03 | "现在还行" (the installed left column with 对话 turned to the lower right) | Accepted for now: the 16-unit set with round 1.25-unit lines, outline at rest and filled when chosen, and 对话 as it is. |
| 2026-12-03 | "先学", then of a sheet of Grok Build's look measured beside Dou's: "1. 像 Grok 吧；2. 都好"; then of the built result beside the old one: "就这样来说，我感觉左边更好看一些", and of its empty send button, faded to grey: "这不对吧" | Rejected as built; the look stays as it was. The attempt (Max's words in a full-width box on the left, ink in four strengths on a #F7F7F7 ground, lines instead of shadows, steps without icons, 14-point text) is kept on branch `max/grok-look`, its measurements in the reference folder's README. A look chosen from words is not chosen until it is seen built beside what it replaces. |
| 2026-12-03 | "这些感觉还很糙" (a new job told twice under its answer, "已加定时任务 …" and "改了 定时任务" with 撤销 alone on a line; the failed turn in red with a filled 再试一次), then "这块有去分析和调研吗，还是拍脑袋做的" of the agent's unresearched fix | A change is told once, its 撤销 at the end of the same line, as Cindy's change card does. A failed turn is said in the conversation's ink with red only on its icon (Cindy, Claude), and 再试一次 stays a small button: every app that offers resending in the failed turn draws a button for it (Cindy, Claude, Cursor), none grey text. Evidence: `~/AI/Artifacts/Dou/UI/2026-12-02 Rewrite/49-出错重试和做完回执/`. A visual fix is checked against how others draw the same moment before it is built. |
| 2026-12-03 | "原来问题是…再试一次的按钮和你对话按钮太像了" | What was rough about 再试一次 was its fill: the grey capsule of Max's own words, so a button read as something he said. It is an outline now, and no control in the conversation borrows the bubble's fill. |
| 2026-12-03 | "感觉很「散」没有「整体性」" (icon, sentence and button each floating), then "A 再打磨打磨" of A (one outlined block, the button at its end) beside B (the button after the sentence, no block) | A failed turn is one block. Polished: corners concentric, the block as wide as its words, 没做完 leading and the reason quieter, the block filling the column when the words wrap. |
| 2026-12-03 | "并没有更好" of the polished block; then of a red mark on his own bubble (as Messages): "如果你写信息的话…对方流式输出到一半没有了…你考虑过吗"; of a red dot where Dou stopped: "太丑了 bro"; of 没做完 · 再试一次 in the footer: "还不如一开始的矩形框" | The first block stands: full width, one outline, the words in the reading ink, a small outlined capsule. A reply cut off half-way keeps its words, the block under them. An analogy from another app is checked against every case of Dou's own before it is drawn. |
| 2026-12-04 | "一定要说「没做完」之类的吗", then "我的意思是让你去调研"; of four wordings side by side (没做完 and the reason / the state alone as Claude / one sentence of what happened as Orca and Cindy / Dou in the first person as Warp): "B" | The block says one sentence of what happened and what became of the reply, no label: "模型的连接断了，回复没写完。" "模型服务一直很忙，这次没有回复。" Advice only where sending it again would not help. |
| 2026-12-03 | Of the steps folded into one line above an answer ("做了 x 秒 ›", then "查了 2 处笔记 ›"): "为什么加：做了 x 秒 意义是什么", "我觉得什么都不说就可以", then of seven products side by side: "A（什么都不说）" | No line above an answer says how Dou got there; the steps stay where they were. Branch `max/steps-fold` is not merged. |
| 2026-12-03 | Of the failed turn's caption, the search page's "连不上：Dou 现在不在线。" and "搜你和 Dou 说过的每一句话。": "我觉得你写太多这样的小字解释了，很违反UI设计哲学", "这里也一样" | No helper sentences, empty-page descriptions or status captions. An empty page shows its title or face only; state is one word or a mark (连不上 beside the face), its reason on hover or tap; a search that finds nothing does not advise. |

Standing from before, in `AGENTS.md`: Dou is someone Max talks to, so there are no chats to start or switch and no
commands; a change lands on the Mac, the iPhone and Android together; every UI change is looked at as a picture, light
and dark, before Max sees it.

## Structure

```
design/tokens.json ─┐                          ┌─ Tokens.swift, IconDrawings.swift ─ DouKit/UI/*.swift ─┬─ Mac shell    (clients/mac)
design/icons/*.svg ─┴─ node scripts/tokens.ts ─┤    (conversation, composer, note, timetable)           └─ iPhone shell (clients/ios)
                                               └─ Tokens.kt ─ Compose views (clients/android; icons not yet: Android waits)
```

Tokens hold only what is Dou's own. Everything else is the platform's: semantic colours, text styles, materials, bars.

## The design

| Part | What it is |
| --- | --- |
| Window | Mac: icons straight on the window down its leading edge below the window's buttons, with no panel behind them and one shape behind the chosen one (Dou's face, 对话, 定时任务, 搜索, 设置 at the foot) chooses the page; a page is its name large at the head of the conversation's own column; a job or a note opened from a page shows in the system inspector, closed from the toolbar's trailing edge; the toolbar holds nothing else. iPhone and Android: they push over the conversation. |
| Dou's words | Reading text without a box: 15 pt on the Mac (scaled by ⌘+/⌘-), the body text style on phones. |
| Max's words | A quiet bubble on the right (`bubble`). |
| Sources | The quoted note line under a highlighter band (`marked`), the one colour in the conversation, with the note and line under it; pressing it opens the note at that line. |
| What Dou did | Secondary lines under the answer, run together: what a change did (a schedule change only so, not again as its note), the other notes changed, 撤销, web pages read. No cards, chips or outlines. |
| Didn't finish | What Dou had written stays; under it one outlined block as wide as the column: a red warning icon, one sentence in the reading ink of what happened and what became of the reply ("模型的连接断了，回复没写完。"), and 再试一次 at its end while resending is safe, a small outlined capsule. Nothing in the conversation but Max's words is filled with `bubble`. |
| Time | Centred, small, only where the conversation picks up again: a new day, an hour of quiet, another entrance. |
| Composer | One rounded field floating over the foot, without a placeholder. Its button sends; while Dou works its other face stops. Pictures and files are pasted or dropped in. |
| Pages beside the conversation | One language (`DouHeader`, `Part`, `Row` in DouKit): Dou's face, name and state at the head of a page about him; a part is a small title, a rule and its rows; no boxes; ink fills only the one thing there is to do. |
| 定时任务 | One list, what comes next first and paused jobs last: the name, under it how often and what it does, when it comes next at the edge. A job's page leads with when it comes and its switch, then what it does, its runs, and 在笔记里看 / 试跑 / 删除 as words. |
| 插件 | A part of the Mac's 设置 page. |
| First run, recovery, pairing | Centred on an empty page: Dou's face, what is the matter in a line or two, one ink capsule for the thing to do and a quiet capsule beside it. A form is typed on the page: a small label, the field, a rule. No grouped boxes, no system empty states. |
| Photo viewer, scanner | Dark whatever the appearance: the picture or the camera takes everything, with one round close button; the scanner says where to point. |
| Icons | Dou's own, never a system symbol (Max's rule, 2026-12-02). Each is an SVG in `design/icons`: centre lines on a 16-unit grid, one round line 1.25 units wide, an element marked `body` filled and one marked `cut` taken out of it in the filled form; `scripts/tokens.ts` writes them for `Icon` in DouKit. An icon is as large as the text beside it (13 pt beside footnotes, 18 in the Mac's left column, 20 in the iPhone's bar); its line grows from 1.25 points at 16 to 1.5 at 24. Outline at rest; filled when chosen (the Mac's left column), done or acting (the send and stop buttons, a ticked box). The one system glyph left is the iPhone sheet's close button, which is the system's control. Max accepted the left column as installed on 2026-12-03 ("现在还行"); the other shapes are the agent's and not looked at by him one by one. |
| Colour | None of Dou's own beyond the highlighter, `ok` and `danger`. What can be pressed is ink. |
| Motion | Six kinds in `Motion`, none bounces, Reduce Motion turns movement into a fade. |

## Checking a change

Mac: a Debug build with `DOU_CAPTURE=1` against `node scripts/dev-service.ts <port> <dir>` (`Capture.swift` lists the
switches). iPhone: the `Dou` simulator with `DOU_ADDRESS`, `DOU_TOKEN` and `DOU_SHOW` (`MainView.swift`). A primary Mac's pages come from a made-up `DOU_CONFIG_DIR` and
`DOU_STATE_DIR` (recovery) or `DOU_CAPTURE_AS=primary|secondary` (Settings); the simulator shows the scanner with black
for the camera (`DOU_SHOW=scan`). Look at the whole screen, then each corner, in light and dark.
