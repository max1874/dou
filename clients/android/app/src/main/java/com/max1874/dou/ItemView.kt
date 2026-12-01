package com.max1874.dou

import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.BitmapFactory
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Ordinary links keep their line. A citation also carries the wording saved with the answer. */
data class NoteReference(val path: String, val line: Int? = null, val quote: String? = null, val source: String? = null) {
    constructor(citation: Citation) : this(citation.path, citation.line, citation.quote, citation.source)
}

/**
 * One entry of the conversation (`DESIGN.md`, "大刀阔斧"): what Max said in a bubble on the right, Dou's answer in a bubble
 * on the left, and under it only what backs the answer (the lines it drew on, the web pages) and what it changed. How Dou
 * got there (its steps, how long it took) is in the bubble's long-press menu, never a line of the conversation.
 */
@Composable
fun ItemView(
    item: Item,
    jobs: List<Schedule.Job>,
    undo: (Item, failed: () -> Unit) -> Unit,
    open: (NoteReference) -> Unit,
    retry: (Item, failed: () -> Unit) -> Unit = { _, _ -> },
    loadImage: suspend (String) -> ByteArray? = { null },
) {
    when {
        item.entrance == Item.Entrance.SCHEDULE -> {
            val scheduled = Scheduled(item, jobs)
            if (item.kind == Item.Kind.NOTICE) {
                DouSays(scheduled.caption) { Bubble(copy = scheduled.text) { ReplyText(scheduled.text, item.verbatim) } }
            } else {
                DouSays(scheduled.caption ?: scheduled.name, item.scheduleInstruction) { Answer(item, undo, open, retry) }
            }
        }
        item.kind == Item.Kind.NOTICE -> Text(
            item.text,
            Modifier.fillMaxWidth(),
            style = MaterialTheme.typography.bodySmall,
            color = Dou.colors.faint,
            textAlign = TextAlign.Center,
        )
        else -> Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Prompt(item, loadImage)
            Answer(item, undo, open, retry)
        }
    }
}

/** What a message Dou sent on its schedule says about itself (the Mac's `Scheduled`): which job, how often, how late. */
class Scheduled(item: Item, jobs: List<Schedule.Job>) {
    /** The job's name as 定时任务 lists it, or what kind of message it is: "GitHub 涨星", "定时提醒". */
    val name: String

    /** "GitHub 涨星 · 每周日 09:00 · 晚了 12 小时", when it says more than "定时提醒": a one-off reminder needs no label. */
    val caption: String?

    /** What was said, without the "（晚了 13 小时）" Feishu needs at its end. */
    val text: String

    init {
        val notice = item.kind == Item.Kind.NOTICE
        var text = item.text
        var late: String? = null
        var time: String? = null
        if (notice) {
            lateness.findAll(text).lastOrNull()?.takeIf { it.range.last == text.lastIndex }?.let {
                late = it.groupValues[1]
                text = text.removeRange(it.range)
            }
        } else {
            // "定时任务到点了（每周日 09:00（晚了 12 小时））：…"
            val open = item.prompt.indexOf('（')
            val close = item.prompt.indexOf("）：")
            if (open in 0..<close) {
                val inside = item.prompt.substring(open + 1, close)
                late = lateness.find(inside)?.groupValues?.get(1)
                time = inside.replace(lateness, "").trim()
            }
        }
        val said = if (notice) text else item.scheduleInstruction
        // A job's text up to its first placeholder ({剩余天数}) is what every message it sends starts with.
        val job = jobs.firstOrNull { job ->
            val fixed = job.text.substringBefore('{')
            fixed.isNotEmpty() && said.startsWith(fixed) && (time == null || job.time == time)
        }
        name = job?.name ?: if (notice) "定时提醒" else "定时任务"
        // A one-off job's date is the time line's above it; only a repeating one says when it comes round.
        val extra = listOfNotNull((time ?: job?.time)?.takeIf { '每' in it }, if (item.isScheduledTest) "试跑" else late)
        caption = if (job?.name != null || extra.isNotEmpty()) (listOf(name) + extra).joinToString(" · ") else null
        this.text = text
    }

    private companion object {
        val lateness = Regex("（(晚了 [^（）]+)）")
    }
}

/** Something Dou says on his own, under a small label saying what it is; a scheduled task's label opens its instruction. */
@Composable
private fun DouSays(caption: String?, instruction: String = "", content: @Composable () -> Unit) {
    var expanded by rememberSaveable(caption, instruction) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        if (caption != null) {
            Row(
                Modifier.padding(start = 6.dp)
                    .clickable(enabled = instruction.isNotEmpty(), onClickLabel = if (expanded) "收起任务指令" else "查看任务指令") { expanded = !expanded },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(caption, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint)
                if (instruction.isNotEmpty()) Chevron(expanded)
            }
            Fold(expanded && instruction.isNotEmpty()) {
                Text(
                    stripInlineMarkdown(instruction),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp),
                    color = Dou.colors.sub,
                    modifier = Modifier.fillMaxWidth(0.88f)
                        .border(1.dp, Dou.colors.line, RoundedCornerShape(14.dp))
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
        content()
    }
}

/** A fold's chevron, turning on the same spring as the fold opens. */
@Composable
private fun Chevron(expanded: Boolean) {
    val angle by animateFloatAsState(if (expanded) 90f else 0f, Motion.EXPAND.spec(), label = "chevron")
    Icon(painterResource(R.drawable.ic_arrow_right), contentDescription = null, tint = Dou.colors.faint, modifier = Modifier.size(13.dp).rotate(angle))
}

/**
 * One side's bubble, as wide as what it holds. Holding it opens 复制 and, for Dou's, how he got there ([how]), the phone's
 * stand-in for the Mac's tooltip.
 */
@Composable
private fun Bubble(color: Color = Dou.colors.bubble, copy: String = "", how: String = "", content: @Composable () -> Unit) {
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    var menu by remember { mutableStateOf(false) }
    Box {
        Box(
            Modifier.clip(RoundedCornerShape(18.dp))
                .background(color)
                .then(
                    if (copy.isEmpty() && how.isEmpty()) Modifier
                    else Modifier.pointerInput(Unit) {
                        detectTapGestures(onLongPress = {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            menu = true
                        })
                    },
                )
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            CompositionLocalProvider(LocalContentColor provides Dou.colors.text) { content() }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            if (how.isNotEmpty()) {
                DropdownMenuItem(text = { Text(how, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub) }, onClick = {}, enabled = false)
            }
            if (copy.isNotEmpty()) {
                DropdownMenuItem(
                    text = { Text("复制") },
                    leadingIcon = { Icon(painterResource(R.drawable.ic_copy), contentDescription = null, modifier = Modifier.size(18.dp)) },
                    onClick = {
                        menu = false
                        context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Dou", copy))
                        haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                    },
                )
            }
        }
    }
}

@Composable
private fun Prompt(item: Item, loadImage: suspend (String) -> ByteArray?) {
    Column(Modifier.fillMaxWidth().padding(start = 48.dp), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item.quote?.let { quote ->
            Text(quote.line, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (item.ownImages.isNotEmpty() || item.files.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (name in item.ownImages) MessageImageThumbnail(name, loadImage)
                for (file in item.files) Chip("${file.name} · ${file.size.sizeText}", painterResource(R.drawable.ic_doc))
            }
        }
        val words = item.words
        if (words.isNotEmpty()) Bubble(Dou.colors.user, copy = words) { Text(words, style = MaterialTheme.typography.bodyLarge) }
    }
}

@Composable
private fun MessageImageThumbnail(name: String, loadImage: suspend (String) -> ByteArray?) {
    var bitmap by remember(name) { mutableStateOf<ImageBitmap?>(null) }
    var failed by remember(name) { mutableStateOf(false) }
    var open by rememberSaveable(name) { mutableStateOf(false) }
    LaunchedEffect(name) {
        val bytes = loadImage(name)
        val decoded = bytes?.let { data ->
            withContext(Dispatchers.Default) {
                BitmapFactory.decodeByteArray(data, 0, data.size)?.asImageBitmap()
            }
        }
        if (decoded != null) bitmap = decoded else failed = true
    }
    val shape = RoundedCornerShape(16.dp)
    // The image arrives as a presence: it fades in where the waiting frame was, and the frame takes the image's size.
    Crossfade(bitmap to failed, Modifier.animateContentSize(Motion.PRESENCE.spec()), Motion.PRESENCE.spec(), label = "image") { (loaded, failed) ->
        when {
            loaded != null -> Image(
                bitmap = loaded,
                contentDescription = "图片",
                contentScale = ContentScale.Fit,
                modifier = Modifier.widthIn(max = 220.dp).heightIn(max = 180.dp).clip(shape)
                    .clickable(onClickLabel = "看大图") { open = true },
            )
            failed -> Chip("图片不可用")
            else -> Box(Modifier.size(110.dp, 84.dp).background(Dou.colors.chip, shape), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Dou.colors.sub)
            }
        }
    }
    if (open) bitmap?.let { ImageViewer(it) { open = false } }
}

/** Dou's answer to a task: the bubble, then the lines it drew on and the chips for what it changed and the pages it read. */
@Composable
private fun Answer(item: Item, undo: (Item, failed: () -> Unit) -> Unit, open: (NoteReference) -> Unit, retry: (Item, failed: () -> Unit) -> Unit) {
    // What the changes did ("已加定时任务 · 每月 5 日 08:00 · …"), once done; while running the last one is his status.
    val events = if (item.status == Item.Status.RUNNING) emptyList() else item.events
    Column(Modifier.fillMaxWidth(0.88f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Bubble(copy = if (item.copyable) item.text else "", how = if (item.steps.isEmpty()) "" else item.stepsLine) {
            Swap(item.status) { status -> Reply(item, status, retry) }
        }
        if (item.citations.isNotEmpty()) Quotes(item.citations, open)
        if (events.isNotEmpty() || item.changes.isNotEmpty() || item.links.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (event in events) Chip(event, rememberVectorPainter(Icons.Filled.Check))
                if (item.changes.isNotEmpty()) ChangeChips(item, open) { failed -> undo(item, failed) }
                if (item.links.isNotEmpty()) SourcesChip(item.links)
            }
        }
    }
}

/** What the bubble says in each state: the reply streaming in is never animated, only the state changing around it. */
@Composable
private fun Reply(item: Item, status: Item.Status, retry: (Item, failed: () -> Unit) -> Unit) {
    val quiet = MaterialTheme.typography.bodyMedium
    when (status) {
        Item.Status.QUEUED -> Text("排着队，前面的做完就做", style = quiet, color = Dou.colors.sub)
        Item.Status.RUNNING -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Thinking(item)
            if (item.text.isNotEmpty()) ReplyText(item.text, item.verbatim)
        }
        Item.Status.DONE -> ReplyText(item.text.ifEmpty { "做完了。" }, item.verbatim)
        Item.Status.STOPPED -> Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (item.text.isNotEmpty()) ReplyText(item.text, item.verbatim)
            Text("已停止", style = quiet, color = Dou.colors.sub)
        }
        Item.Status.UNFINISHED -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(painterResource(R.drawable.ic_error), contentDescription = null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 2.dp).size(16.dp))
                Text("没做完：${item.text}", style = quiet, color = MaterialTheme.colorScheme.error)
            }
            // Sent again, the new attempt is its own message below, so the button goes away.
            var retried by rememberSaveable(item.id + ":retried") { mutableStateOf(false) }
            if (item.retryable && !retried) {
                Chip("再试一次", color = Dou.colors.win) {
                    retried = true
                    retry(item) { retried = false }
                }
            }
        }
    }
}

/** What Dou is doing, said in his bubble while he does it: the step he is on, or what he is waiting for. */
@Composable
private fun Thinking(item: Item) {
    val status = when {
        item.background -> "在后台做，做完告诉你"
        item.events.isNotEmpty() -> item.events.last()
        else -> item.steps.lastOrNull()?.label ?: if (item.text.isEmpty()) "在想…" else "在写…"
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.size(7.dp).breathing().background(Dou.colors.sub, CircleShape))
        Swap(status) { Text(it, style = MaterialTheme.typography.bodyMedium, color = Dou.colors.sub, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    }
}

/**
 * A small rounded label under a bubble: what a change did, a note Dou changed, the web pages he read, 撤销, 再试一次. It
 * acts when given [action], and keeps the mockup's height rather than Material's 48 dp touch target.
 */
@Composable
private fun Chip(text: String, icon: Painter? = null, color: Color = Dou.colors.chip, enabled: Boolean = true, action: (() -> Unit)? = null) {
    val label = @Composable {
        Row(
            Modifier.padding(horizontal = 11.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            if (icon != null) Icon(icon, contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(13.dp))
            Text(text, style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp), color = Dou.colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        if (action == null) Surface(shape = CircleShape, color = color) { label() }
        else Surface(onClick = action, enabled = enabled, shape = CircleShape, color = color) { label() }
    }
}

/** The notes Dou changed, one chip each, which open the note; 撤销 beside them while the change can still be undone. */
@Composable
private fun ChangeChips(item: Item, open: (NoteReference) -> Unit, undo: (failed: () -> Unit) -> Unit) {
    // The agent words an undone change's commit "已撤销，提交 …".
    val undone = item.commit.startsWith("已撤销")
    var confirming by remember { mutableStateOf(false) }
    var undoing by remember(item.commit) { mutableStateOf(false) }
    for (path in item.changes) {
        Chip(if (undone) "已撤销 ${path.noteName}" else path.noteName, painterResource(if (undone) R.drawable.ic_undo else R.drawable.ic_doc)) {
            open(NoteReference(path))
        }
    }
    if (item.undoable && !undone) {
        Chip(if (undoing) "正在撤销" else "撤销", painterResource(R.drawable.ic_undo), enabled = !undoing) { confirming = true }
    }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text("撤销这次改动？") },
            text = { Text("${item.changes.joinToString("、") { it.noteName }} 会回到 Dou 改之前的样子。") },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    undoing = true
                    undo { undoing = false }
                }) { Text("撤销", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text("取消") } },
        )
    }
}

/** The web pages the answer read, as one chip that opens them in a sheet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SourcesChip(links: List<WebLink>) {
    val uris = LocalUriHandler.current
    var showing by remember { mutableStateOf(false) }
    val first = links.first()
    Chip(if (links.size == 1) first.site else "${first.site} 等 ${links.size} 个网页", painterResource(R.drawable.ic_globe)) { showing = true }
    if (!showing) return
    ModalBottomSheet(onDismissRequest = { showing = false }, containerColor = Dou.colors.win) {
        Column(
            Modifier.fillMaxWidth().padding(start = 22.dp, end = 22.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                "网页来源",
                style = MaterialTheme.typography.titleLarge.copy(fontSize = 16.sp),
                color = Dou.colors.text,
                modifier = Modifier.padding(bottom = 10.dp),
            )
            links.forEachIndexed { index, link ->
                if (index > 0) HorizontalDivider(thickness = 0.5.dp, color = Dou.colors.line)
                Row(
                    Modifier.fillMaxWidth()
                        .clickable {
                            showing = false
                            runCatching { uris.openUri(link.url) }
                        }
                        .padding(vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(Modifier.size(30.dp).background(Dou.colors.chip, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(painterResource(R.drawable.ic_globe), null, tint = Dou.colors.sub, modifier = Modifier.size(15.dp))
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            link.title.ifBlank { link.site },
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                            color = Dou.colors.text,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(link.site, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

/**
 * The answer's sources as the lines themselves, highlighted the way Max would mark them in his notes, each in a soft card
 * that opens the note at that line: two show, the rest behind one chip.
 */
@Composable
private fun Quotes(citations: List<Citation>, open: (NoteReference) -> Unit) {
    var showsAll by rememberSaveable(citations) { mutableStateOf(false) }
    val unique = citations.distinct()
    // Each card carries the gap above it, so the folded ones open and close with theirs.
    Column {
        for ((index, citation) in unique.take(2).withIndex()) QuoteCard(citation, open, Modifier.padding(top = if (index > 0) 6.dp else 0.dp))
        if (unique.size > 2) {
            Fold(showsAll) {
                Column { for (citation in unique.drop(2)) QuoteCard(citation, open, Modifier.padding(top = 6.dp)) }
            }
            Box(Modifier.padding(top = 6.dp)) {
                Chip(if (showsAll) "收起" else "还有 ${unique.size - 2} 处出处") { showsAll = !showsAll }
            }
        }
    }
}

@Composable
private fun QuoteCard(citation: Citation, open: (NoteReference) -> Unit, modifier: Modifier) {
    val quote = plainLine(citation.quote)
    Column(
        modifier.fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(Dou.colors.chip)
            .clickable { open(NoteReference(citation)) }
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) { contentDescription = "出处：${citation.path} 第 ${citation.line} 行：${citation.quote}" },
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (quote.isNotEmpty()) MarkedText(quote, MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, lineHeight = 24.sp), maxLines = 3)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Icon(painterResource(R.drawable.ic_doc), contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(13.dp))
            Text("${citation.path.noteName} · 第 ${citation.line} 行", style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub)
        }
    }
}

/**
 * One line of a note as it reads in the note, not as it is typed: Markdown's marks left out and a table row as its cells,
 * indentation and list marks kept. The second value says whether the line is a heading.
 */
fun noteLine(line: String): Pair<String, Boolean> {
    val trimmed = line.trim()
    return when {
        trimmed.isEmpty() -> " " to false
        trimmed.startsWith("#") -> plainLine(trimmed) to true
        // The row of dashes under a table's header says nothing.
        trimmed.startsWith("|") -> plainLine(trimmed).let { cells -> if (cells.all { it in "-: ·" }) " " else cells } to false
        else -> line.takeWhile { it.isWhitespace() } + stripInlineMarkdown(trimmed) to false
    }
}

/** A note line as prose: table cells joined with " · ", list and heading marks and inline Markdown dropped. */
fun plainLine(line: String): String {
    val trimmed = line.trim()
    val text = if (trimmed.startsWith("|")) trimmed.split('|').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
    else trimmed.replace(Regex("^(#+|[-*+]|\\d+[.)])\\s+"), "")
    return stripInlineMarkdown(text)
}
