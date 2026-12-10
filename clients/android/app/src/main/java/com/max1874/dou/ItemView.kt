package com.max1874.dou

import android.animation.ValueAnimator
import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.PI
import kotlin.math.cos

/**
 * One exchange: what Max said in a bubble on the right; what Dou answered as text to read on the left, and under it the
 * note lines it came from, highlighted, then what it changed. How Dou got there is in the answer's long-press menu.
 */
@Composable
fun ItemView(item: Item) {
    val jobs = LocalConversation.current.schedule?.jobs.orEmpty()
    when {
        item.entrance == Item.Entrance.SCHEDULE -> {
            val scheduled = Scheduled(item, jobs)
            if (item.kind == Item.Kind.NOTICE) {
                Said(scheduled.caption) { Copyable(scheduled.text) { ReplyText(scheduled.text, item.verbatim) } }
            } else {
                Said(scheduled.caption ?: scheduled.name, item.scheduleInstruction) { Answer(item) }
            }
        }
        item.kind == Item.Kind.NOTICE -> Text(
            item.text, Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodySmall, color = secondary, textAlign = TextAlign.Center,
        )
        else -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Prompt(item)
            // Gone to the background: its answer is said later, where and when it comes.
            if (!item.threaded) Answer(item)
        }
    }
}

/** Something Dou says on his schedule, under a small line naming the job. A task's line opens what the job told him to do. */
@Composable
private fun Said(caption: String?, instruction: String = "", content: @Composable () -> Unit) {
    var shows by rememberSaveable(caption, instruction) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (caption != null) {
            Row(
                Modifier.clickable(instruction.isNotEmpty(), onClickLabel = if (shows) "收起这个定时任务的指令" else "看这个定时任务让 Dou 做什么") { shows = !shows },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(painterResource(R.drawable.ic_schedule), null, Modifier.size(14.dp), tint = secondary)
                Text(caption, style = MaterialTheme.typography.bodySmall, color = secondary)
                if (instruction.isNotEmpty()) {
                    val angle by animateFloatAsState(if (shows) 90f else 0f, Motion.EXPAND.spec(), label = "chevron")
                    Icon(painterResource(R.drawable.ic_arrow_right), null, Modifier.size(16.dp).rotate(angle), tint = MaterialTheme.colorScheme.outline)
                }
            }
            AnimatedVisibility(shows) { Ruled { Text(instruction, style = MaterialTheme.typography.bodySmall, color = secondary) } }
        }
        content()
    }
}

/** Words set off by a rule at their left, as a quotation is. */
@Composable
private fun Ruled(content: @Composable () -> Unit) {
    Row(Modifier.height(IntrinsicSize.Min)) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(2.dp)))
        Box(Modifier.padding(start = 9.dp)) { content() }
    }
}

/** Holding it offers 复制, and for an answer how Dou got there: the phone's stand-in for the Mac's tooltip. */
@Composable
private fun Copyable(text: String, how: String = "", content: @Composable () -> Unit) {
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    var menu by remember { mutableStateOf(false) }
    Box(if (text.isEmpty()) Modifier else Modifier.pointerInput(text) {
        detectTapGestures(onLongPress = {
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            menu = true
        })
    }) {
        content()
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            if (how.isNotEmpty()) DropdownMenuItem(text = { Text(how, style = MaterialTheme.typography.bodySmall) }, onClick = {}, enabled = false)
            DropdownMenuItem(
                text = { Text("复制") },
                leadingIcon = { Icon(painterResource(R.drawable.ic_copy), null, Modifier.size(18.dp)) },
                onClick = {
                    menu = false
                    context.copy(text)
                },
            )
        }
    }
}

@Composable
private fun Prompt(item: Item) {
    Column(Modifier.fillMaxWidth().padding(start = 64.dp), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item.quote?.let { Text(it.line, style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        if (item.ownImages.isNotEmpty() || item.files.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (name in item.ownImages) Thumbnail(name)
                for (file in item.files) FileChip(file.name, file.size.sizeText)
            }
        }
        if (item.threaded) {
            ThreadCard(item)
        } else if (item.words.isNotEmpty()) {
            Copyable(item.words) {
                Text(
                    item.words,
                    Modifier.background(Tokens.bubble.color, RoundedCornerShape(Tokens.bubbleRadius)).padding(horizontal = 14.dp, vertical = 9.dp),
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
        }
    }
}

/** A file sent, or about to be: its name and size. */
@Composable
fun FileChip(name: String, size: String) {
    Row(
        Modifier.background(Tokens.bubble.color, CircleShape).padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(painterResource(R.drawable.ic_doc), null, Modifier.size(14.dp))
        Text(
            buildAnnotatedString {
                append(name)
                withStyle(SpanStyle(color = secondary)) { append("  $size") }
            },
            style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
        )
    }
}

@Composable
private fun Thumbnail(name: String) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    // Null while loading; a failed load is a bitmap-less Result.
    var photo by remember(name) { mutableStateOf<Result<ImageBitmap>?>(null) }
    LaunchedEffect(name) {
        val bytes = conversation.imageBytes(name)
        photo = withContext(Dispatchers.Default) { bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) } }
            ?.let { Result.success(it.asImageBitmap()) } ?: Result.failure(DouError("图片不可用"))
    }
    val height = Tokens.thumbnail
    val shape = RoundedCornerShape(14.dp)
    Crossfade(photo, animationSpec = Motion.PRESENCE.spec(), label = "photo") { loaded ->
        val image = loaded?.getOrNull()
        when {
            image != null -> {
                // As wide as the picture is, within limits, so a screenshot is not cropped to a portrait.
                val width = (height * image.width.toFloat() / image.height).coerceIn(height * 0.56f, height * 1.5f)
                Image(
                    image, "看大图", Modifier.size(width, height).clip(shape).clickable { screens.viewing = image },
                    contentScale = ContentScale.Crop,
                )
            }
            loaded != null -> Text("图片不可用", style = MaterialTheme.typography.bodySmall, color = secondary)
            else -> Box(Modifier.size(height * 0.75f, height).background(Tokens.bubble.color, shape), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            }
        }
    }
}

@Composable
fun Answer(item: Item) {
    Column(Modifier.fillMaxWidth().animateContentSize(Motion.SWAP.spec()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Copyable(if (item.copyable) item.text else "", if (item.steps.isEmpty()) "" else item.stepsLine) { Reply(item) }
        if (item.citations.isNotEmpty()) Quotes(item.citations)
        if (item.status != Item.Status.RUNNING && (item.events.isNotEmpty() || item.changes.isNotEmpty() || item.links.isNotEmpty())) {
            // One run of quiet lines, so 撤销 follows what it undoes instead of standing on a line of its own.
            FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                // What a change did ("已加定时任务 · 每月 5 日 08:00 · …"): nothing else confirms a schedule was read right.
                for (event in item.events) {
                    Row(Modifier.padding(vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        Icon(Icons.Outlined.CheckCircle, null, Modifier.size(16.dp), tint = secondary)
                        Text(event, style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                Changes(item)
                if (item.links.isNotEmpty()) WebSources(item.links)
            }
        }
    }
}

@Composable
private fun Reply(item: Item) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        when (item.status) {
            Item.Status.QUEUED -> Text("排着队，前面的做完就做", style = MaterialTheme.typography.bodyLarge, color = secondary)
            Item.Status.RUNNING -> {
                if (item.text.isNotEmpty()) ReplyText(item.text, item.verbatim)
                Working(item)
            }
            Item.Status.DONE -> ReplyText(item.text.ifEmpty { "做完了。" }, item.verbatim)
            Item.Status.STOPPED -> {
                if (item.text.isNotEmpty()) ReplyText(item.text, item.verbatim)
                Text("已停止", style = MaterialTheme.typography.bodySmall, color = secondary)
            }
            Item.Status.UNFINISHED -> {
                // Sent again, the new attempt is its own message below, so the button goes away.
                val screens = LocalScreens.current
                val conversation = LocalConversation.current
                var retried by rememberSaveable(item.id) { mutableStateOf(false) }
                // What Dou had written stays, and under it one outlined block says why he stopped and offers to send it again:
                // the reason in the reading ink, red only on the icon, the button an outline since `bubble` is Max's words (DESIGN.md).
                if (item.failure != null && item.text.isNotEmpty()) ReplyText(item.text, item.verbatim)
                Row(
                    Modifier.fillMaxWidth().border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(12.dp))
                        .padding(start = 14.dp, end = 10.dp, top = 10.dp, bottom = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(painterResource(R.drawable.ic_warning), null, Modifier.padding(top = 2.dp).size(16.dp), tint = Tokens.danger.color)
                        Text(item.failure ?: item.text, style = MaterialTheme.typography.bodyMedium)
                    }
                    if (item.retryable && !retried) Text(
                        "再试一次",
                        Modifier.clip(CircleShape).border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape)
                            .clickable(role = Role.Button) {
                                retried = true
                                screens.attempt({ retried = false }) { conversation.retry(item) }
                            }.padding(horizontal = 12.dp, vertical = 5.dp),
                        style = MaterialTheme.typography.labelLarge,
                    )
                }
            }
        }
    }
}

/** What Dou is doing, said while he does it: the step he is on, or what he waits for. */
@Composable
private fun Working(item: Item) {
    // Nothing while he only thinks or writes: the dots say that (Max, 2026-12-10, of 「在想…」: "有点土").
    val status = when {
        item.background -> "在后台做，做完告诉你"
        else -> item.events.lastOrNull() ?: item.steps.lastOrNull()?.label
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Typing()
        // A space keeps the line's height while there are no words.
        Crossfade(status ?: " ", animationSpec = Motion.SWAP.spec(), label = "status") {
            Text(it, style = MaterialTheme.typography.bodyLarge, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Dou about to speak, as someone typing: three dots in the reading ink rising and brightening in turn, sized by the text. */
@Composable
private fun Typing() {
    val dot = 5.dp * LocalDensity.current.fontScale
    val lift = if (ValueAnimator.areAnimatorsEnabled()) dot * 0.4f else 0.dp
    val turn by rememberInfiniteTransition(label = "typing")
        .animateFloat(0f, 1f, infiniteRepeatable(tween(1200, easing = LinearEasing)), label = "turn")
    val ink = MaterialTheme.colorScheme.onSurface
    Row(
        Modifier.padding(top = lift).semantics { contentDescription = "Dou 在想" },
        horizontalArrangement = Arrangement.spacedBy(dot * 0.8f),
    ) {
        repeat(3) { index ->
            Box(
                Modifier.size(dot).graphicsLayer {
                    val rise = (1 - cos((turn - index * 0.18f) * 2 * PI.toFloat())) / 2
                    alpha = 0.3f + 0.7f * rise
                    translationY = -lift.toPx() * rise
                }.background(ink, CircleShape),
            )
        }
    }
}

/** The notes Dou changed, each opening the note, and 撤销 while the change can still be undone. */
@Composable
private fun Changes(item: Item) {
    val screens = LocalScreens.current
    val conversation = LocalConversation.current
    // The agent words an undone change's commit "已撤销，提交 …".
    val undone = item.commit.startsWith("已撤销")
    var confirming by remember { mutableStateOf(false) }
    var undoing by remember(item.commit) { mutableStateOf(false) }
    for (path in item.listedChanges) {
        Quiet(
            if (undone) "已撤销对 ${path.noteName} 的改动" else "改了 ${path.noteName}",
            if (undone) painterResource(R.drawable.ic_undo) else rememberVectorPainter(Icons.Outlined.Edit),
        ) { screens.open(Route.Note(NoteReference(path))) }
    }
    if (item.undoable && !undone) Quiet(if (undoing) "正在撤销" else "撤销", enabled = !undoing) { confirming = true }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text("撤销这次改动？") },
            text = { Text("${item.changes.joinToString("、") { it.noteName }} 会回到 Dou 改之前的样子。") },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    undoing = true
                    screens.attempt({ undoing = false }) { conversation.undo(item) }
                }) { Text("撤销", color = Tokens.danger.color) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text("取消") } },
        )
    }
}

/** The web pages the answer cites, behind one line that lists them. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WebSources(links: List<WebLink>) {
    val uris = LocalUriHandler.current
    var showing by remember { mutableStateOf(false) }
    val first = links.first().site
    Box(Modifier.semantics { contentDescription = "查看 ${links.size} 个网页来源" }) {
        Quiet(if (links.size == 1) first else "$first 等 ${links.size} 个网页", painterResource(R.drawable.ic_globe)) { showing = true }
    }
    if (!showing) return
    ModalBottomSheet(onDismissRequest = { showing = false }) {
        Column(Modifier.padding(bottom = 24.dp)) {
            for (link in links) {
                Column(
                    Modifier.fillMaxWidth().clickable {
                        showing = false
                        runCatching { uris.openUri(link.url) }
                    }.padding(horizontal = 24.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(link.title.ifBlank { link.site }, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(link.site, style = MaterialTheme.typography.bodySmall, color = secondary)
                }
            }
        }
    }
}

/**
 * Where the answer came from: the note lines themselves, marked as Max would mark them. The first two show; the rest wait
 * behind one line. Each opens its note at that line.
 */
@Composable
private fun Quotes(citations: List<Citation>) {
    val screens = LocalScreens.current
    var showsAll by rememberSaveable(citations) { mutableStateOf(false) }
    val unique = citations.distinct()
    Column(Modifier.animateContentSize(Motion.EXPAND.spec()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (citation in if (showsAll) unique else unique.take(2)) {
            Column(
                Modifier.fillMaxWidth().clickable { screens.open(Route.Note(NoteReference(citation))) }
                    .semantics(mergeDescendants = true) { contentDescription = "出处：${citation.path} 第 ${citation.line} 行：${citation.quote}" },
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                val quote = plainLine(citation.quote)
                if (quote.isNotEmpty()) MarkedText(quote, MaterialTheme.typography.bodyLarge, Modifier.padding(horizontal = 3.dp), maxLines = 3)
                Text("${citation.path.noteName} · 第 ${citation.line} 行", style = MaterialTheme.typography.bodySmall, color = secondary)
            }
        }
        if (unique.size > 2) Quiet(if (showsAll) "收起" else "还有 ${unique.size - 2} 处出处") { showsAll = !showsAll }
    }
}

/** What a message Dou sent on his schedule says about itself: which job, when it comes round, how late it went out. */
class Scheduled(item: Item, jobs: List<Schedule.Job>) {
    /** The job's name as 定时任务 lists it, or what kind of message it is: "GitHub 涨星", "定时提醒". */
    val name: String

    /** The name with the job's rule and lateness, when it says more than "定时提醒": a one-off reminder needs no label. */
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
        val extra = listOfNotNull((job?.shown?.time ?: time)?.takeIf { '每' in it }, if (item.isScheduledTest) "手动运行" else late)
        caption = if (job?.name != null || extra.isNotEmpty()) (listOf(name) + extra).joinToString(" · ") else null
        this.text = text
    }

    private companion object {
        val lateness = Regex("（(晚了 [^（）]+)）")
    }
}
