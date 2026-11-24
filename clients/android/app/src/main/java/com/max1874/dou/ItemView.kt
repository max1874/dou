package com.max1874.dou

import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Search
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** A note to show, at a line when one is cited. */
data class NoteReference(val path: String, val line: Int? = null)

/**
 * One entry of the conversation (direction C, `DESIGN.md`): Max's message in a soft-grey pill, Dou's reply beneath it
 * without one, the lines it drew on quoted from the notes, then what it did or changed as quiet lines.
 */
@Composable
fun ItemView(
    item: Item,
    undo: (Item, failed: () -> Unit) -> Unit,
    open: (NoteReference) -> Unit,
    retry: (Item, failed: () -> Unit) -> Unit = { _, _ -> },
    loadImage: suspend (String) -> ByteArray? = { null },
) {
    Column(verticalArrangement = Arrangement.spacedBy(28.dp)) {
        if (item.kind == Item.Kind.NOTICE) {
            EventLine(if (item.entrance == Item.Entrance.SCHEDULE) "定时提醒 · ${item.text} · ${item.at.short()}" else item.text)
        } else {
            // A scheduled task says which and when, like the Apple apps, instead of its raw "定时任务到点了（…）：" prompt.
            if (item.entrance == Item.Entrance.SCHEDULE) {
                val label = if (item.prompt.startsWith("定时任务试跑")) "定时任务试跑" else "定时任务"
                Faint("$label · ${item.at.short()} · ${item.prompt.substringAfter('：').trim()}", maxLines = 2)
            } else {
                Prompt(item, loadImage)
            }
            Reply(item, open, retry)
            for (event in item.events) EventLine(event)
            if (item.changes.isNotEmpty()) ChangeCard(item, { failed -> undo(item, failed) }, open)
        }
    }
}

@Composable
private fun Prompt(item: Item, loadImage: suspend (String) -> ByteArray?) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item.entrance.place?.let { place ->
            Text("$place · ${item.at.short()}", style = MaterialTheme.typography.labelSmall, color = Dou.colors.faint)
        }
        item.quote?.let { quote ->
            Text(
                quote.line,
                style = MaterialTheme.typography.bodySmall,
                color = Dou.colors.sub,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth(0.82f),
                textAlign = TextAlign.End,
            )
        }
        if (item.ownImages.isNotEmpty()) {
            FlowRow(
                modifier = Modifier.fillMaxWidth(0.82f),
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                for (name in item.ownImages) {
                    MessageImageThumbnail(name, loadImage)
                }
            }
        }
        if (item.prompt.isNotEmpty()) {
            Box(Modifier.fillMaxWidth(0.82f), contentAlignment = Alignment.CenterEnd) {
                SelectionContainer {
                    Text(
                        item.prompt,
                        style = MaterialTheme.typography.bodyLarge.copy(lineHeight = 22.sp),
                        color = Dou.colors.userText,
                        modifier = Modifier
                            .background(Dou.colors.user, RoundedCornerShape(21.dp))
                            .padding(horizontal = 16.dp, vertical = 11.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun MessageImageThumbnail(name: String, loadImage: suspend (String) -> ByteArray?) {
    var bitmap by remember(name) { mutableStateOf<ImageBitmap?>(null) }
    var failed by remember(name) { mutableStateOf(false) }
    LaunchedEffect(name) {
        val bytes = loadImage(name)
        val decoded = bytes?.let { data ->
            withContext(Dispatchers.Default) {
                BitmapFactory.decodeByteArray(data, 0, data.size)?.asImageBitmap()
            }
        }
        if (decoded != null) bitmap = decoded else failed = true
    }
    val shape = RoundedCornerShape(12.dp)
    val loaded = bitmap
    when {
        loaded != null -> Image(
            bitmap = loaded,
            contentDescription = "图片",
            contentScale = ContentScale.Fit,
            modifier = Modifier
                .widthIn(max = 200.dp)
                .heightIn(max = 160.dp)
                .clip(shape)
                .border(0.5.dp, Dou.colors.line, shape),
        )
        failed -> Text(
            "图片不可用",
            style = MaterialTheme.typography.bodySmall,
            color = Dou.colors.sub,
            modifier = Modifier
                .background(Dou.colors.card, RoundedCornerShape(10.dp))
                .border(0.5.dp, Dou.colors.line, RoundedCornerShape(10.dp))
                .padding(horizontal = 10.dp, vertical = 8.dp),
        )
        else -> Box(
            Modifier.size(110.dp, 84.dp)
                .background(Dou.colors.card, shape)
                .border(0.5.dp, Dou.colors.line, shape),
            contentAlignment = Alignment.Center,
        ) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Dou.colors.sub)
        }
    }
}

@Composable
private fun Reply(item: Item, open: (NoteReference) -> Unit, retry: (Item, failed: () -> Unit) -> Unit) {
    Column {
        when (item.status) {
            Item.Status.RUNNING -> Thinking(item)
            Item.Status.QUEUED -> Faint("排队中")
            else -> if (item.steps.isNotEmpty()) Steps(item)
        }
        if (item.text.isNotEmpty()) {
            val unfinished = item.status == Item.Status.UNFINISHED
            CompositionLocalProvider(LocalContentColor provides if (unfinished) Dou.colors.sub else Dou.colors.text) {
                SelectionContainer {
                    Markdown(
                        if (unfinished) "未完成：${item.text}" else item.text,
                        Modifier.padding(top = if (item.steps.isNotEmpty() || item.status == Item.Status.RUNNING) 10.dp else 0.dp),
                    )
                }
            }
        }
        if (item.status == Item.Status.STOPPED) Faint("已停止", Modifier.padding(top = 8.dp))
        if (item.retryable) {
            var retried by rememberSaveable(item.id + ":retried") { mutableStateOf(false) }
            if (!retried) {
                Box(Modifier.padding(top = 8.dp)) {
                    LinkLike("再试一次") {
                        retried = true
                        retry(item) { retried = false }
                    }
                }
            }
        }
        if (item.citations.isNotEmpty()) NoteCitations(item.citations, open)
        if ((item.text.isNotEmpty() && item.status != Item.Status.RUNNING) || item.links.isNotEmpty()) {
            ReplyFooter(item)
        }
    }
}

/** While Dou works on a task: pulsing dot + live tool step, expandable to see steps so far. */
@Composable
private fun Thinking(item: Item) {
    var expanded by rememberSaveable(item.id + ":live") { mutableStateOf(false) }
    val pulse by rememberInfiniteTransition(label = "pulse")
        .animateFloat(0.28f, 1f, infiniteRepeatable(tween(800), RepeatMode.Reverse), label = "alpha")
    val angle by animateFloatAsState(if (expanded) 90f else 0f, label = "liveChevron")
    val headline = if (item.background) "在后台做" else item.steps.lastOrNull()?.label ?: "正在思考…"
    val canExpand = item.steps.size > 1
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.clickable(enabled = canExpand) { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(Modifier.size(7.dp).alpha(pulse).background(Dou.colors.sub, CircleShape))
            Text(
                headline,
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                color = Dou.colors.sub,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            if (canExpand) {
                Icon(
                    painterResource(R.drawable.ic_arrow_right),
                    contentDescription = null,
                    tint = Dou.colors.faint,
                    modifier = Modifier.size(13.dp).rotate(angle),
                )
            }
        }
        AnimatedVisibility(expanded && canExpand) {
            StepTimeline(item.steps)
        }
    }
}

/** A finished task's tool steps, folded into "搜了 2 次网页 · … ›" that opens a clean vertical timeline. */
@Composable
private fun Steps(item: Item) {
    var expanded by rememberSaveable(item.id) { mutableStateOf(false) }
    val angle by animateFloatAsState(if (expanded) 90f else 0f, label = "stepsChevron")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier.clickable { expanded = !expanded }
                .semantics { contentDescription = "${item.stepsLine}，${if (expanded) "收起" else "展开"}" },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                item.stepsLine,
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                color = Dou.colors.sub,
            )
            Icon(
                painterResource(R.drawable.ic_arrow_right),
                contentDescription = null,
                tint = Dou.colors.faint,
                modifier = Modifier.size(13.dp).rotate(angle),
            )
        }
        AnimatedVisibility(expanded) {
            StepTimeline(item.steps)
        }
    }
}

@Composable
private fun StepTimeline(steps: List<Step>) {
    Row(
        Modifier.padding(start = 3.dp, top = 2.dp, bottom = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.width(1.5.dp).height((steps.size * 24).dp.coerceAtLeast(16.dp)).background(Dou.colors.line, CircleShape))
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (step in steps) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    StepIcon(step.name)
                    Text(
                        step.verb,
                        style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium),
                        color = Dou.colors.sub,
                    )
                    val subject = step.displaySubject
                    if (subject.isNotEmpty()) {
                        Text(
                            subject,
                            style = MaterialTheme.typography.bodySmall,
                            color = Dou.colors.faint,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun StepIcon(name: String) {
    val tint = Dou.colors.faint
    when (name) {
        "搜索", "grep", "find", "locate", "查找" -> Icon(Icons.Outlined.Search, null, tint = tint, modifier = Modifier.size(13.dp))
        "打开" -> Icon(painterResource(R.drawable.ic_globe), null, tint = tint, modifier = Modifier.size(13.dp))
        "write", "edit" -> Icon(Icons.Outlined.Edit, null, tint = tint, modifier = Modifier.size(13.dp))
        "stop" -> Icon(painterResource(R.drawable.ic_stop), null, tint = tint, modifier = Modifier.size(13.dp))
        else -> Box(Modifier.padding(horizontal = 4.dp).size(5.dp).background(tint, CircleShape))
    }
}

/** Inline action row under a reply: Copy + compact ChatGPT-style Sources pill opening a bottom sheet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReplyFooter(item: Item) {
    val context = LocalContext.current
    val uris = LocalUriHandler.current
    var copied by remember { mutableStateOf(false) }
    var showSources by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1500)
            copied = false
        }
    }

    Row(
        Modifier.padding(top = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (item.text.isNotEmpty() && item.status != Item.Status.RUNNING) {
            CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
                Box(
                    Modifier
                        .clip(CircleShape)
                        .clickable {
                            val clipboard = context.getSystemService(ClipboardManager::class.java)
                            clipboard?.setPrimaryClip(ClipData.newPlainText("reply", item.text))
                            copied = true
                        }
                        .padding(4.dp)
                        .semantics { contentDescription = if (copied) "已复制" else "复制回复" },
                ) {
                    if (copied) {
                        Icon(Icons.Filled.Check, contentDescription = null, tint = Dou.colors.ok, modifier = Modifier.size(16.dp))
                    } else {
                        Icon(painterResource(R.drawable.ic_copy), contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
        if (item.links.isNotEmpty()) {
            val first = item.links.first()
            val label = if (item.links.size == 1) first.site else "${first.site} 等 ${item.links.size} 个来源"
            CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
                Surface(
                    onClick = { showSources = true },
                    shape = CircleShape,
                    color = Dou.colors.chip,
                    modifier = Modifier.semantics { contentDescription = "查看 $label" },
                ) {
                    Row(
                        Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Icon(painterResource(R.drawable.ic_globe), contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(13.dp))
                        Text(
                            label,
                            style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium),
                            color = Dou.colors.sub,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }

    if (showSources && item.links.isNotEmpty()) {
        ModalBottomSheet(
            onDismissRequest = { showSources = false },
            containerColor = Dou.colors.win,
        ) {
            Column(
                Modifier.fillMaxWidth().padding(start = 22.dp, end = 22.dp, bottom = 28.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    "来源 (${item.links.size})",
                    style = MaterialTheme.typography.titleLarge.copy(fontSize = 16.sp),
                    color = Dou.colors.text,
                    modifier = Modifier.padding(bottom = 10.dp),
                )
                item.links.forEachIndexed { idx, link ->
                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = Dou.colors.line)
                    Row(
                        Modifier.fillMaxWidth()
                            .clickable {
                                showSources = false
                                runCatching { uris.openUri(link.url) }
                            }
                            .padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            Modifier.size(30.dp).background(Dou.colors.chip, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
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
                            Text(
                                link.site,
                                style = MaterialTheme.typography.bodySmall,
                                color = Dou.colors.faint,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * The answer's sources as the quoted lines themselves (direction C, `DESIGN.md`): two show, the rest behind one button;
 * tapping a quote opens the note at that line.
 */
@Composable
private fun NoteCitations(citations: List<Citation>, open: (NoteReference) -> Unit) {
    var showsAll by rememberSaveable(citations) { mutableStateOf(false) }
    val unique = citations.distinct()
    val shown = if (showsAll) unique else unique.take(2)
    Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (citation in shown) {
            val quote = plainLine(citation.quote)
            Column(
                Modifier.fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(Dou.colors.chip)
                    .clickable { open(NoteReference(citation.path, citation.line)) }
                    .padding(horizontal = 14.dp, vertical = 11.dp)
                    .semantics { contentDescription = "出处：${citation.path} 第 ${citation.line} 行：${citation.quote}" },
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (quote.isNotEmpty()) {
                    Text("“$quote”", style = MaterialTheme.typography.bodyMedium, color = Dou.colors.text, maxLines = 4, overflow = TextOverflow.Ellipsis)
                }
                Text(
                    "来自你的笔记 · ${citation.path.fileName.substringBeforeLast('.')} · 第 ${citation.line} 行",
                    style = MaterialTheme.typography.bodySmall,
                    color = Dou.colors.sub,
                )
            }
        }
        if (unique.size > shown.size) {
            Text(
                "还有 ${unique.size - shown.size} 处出处",
                style = MaterialTheme.typography.bodySmall,
                fontWeight = FontWeight.Medium,
                color = Dou.colors.sub,
                modifier = Modifier.clickable { showsAll = true }.padding(vertical = 4.dp),
            )
        }
    }
}

/** A note line as prose: table cells joined with " · ", list and heading marks and inline Markdown dropped. */
private fun plainLine(line: String): String {
    val trimmed = line.trim()
    val text = if (trimmed.startsWith("|")) trimmed.split('|').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
    else trimmed.replace(Regex("^(#+|[-*+]|\\d+[.)])\\s+"), "")
    return stripInlineMarkdown(text)
}

/** What a task changed in the notes, as one quiet line: the files, then 查看 and, while it can, 撤销 (asked first). */
@Composable
private fun ChangeCard(item: Item, undo: (failed: () -> Unit) -> Unit, open: (NoteReference) -> Unit) {
    val files = item.changes.joinToString("、") { it.fileName }
    // The agent words an undone change's commit "已撤销，提交 …".
    val undone = item.commit.startsWith("已撤销")
    var confirming by remember { mutableStateOf(false) }
    var undoing by remember(item.commit) { mutableStateOf(false) }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text("撤销这次改动？") },
            text = { Text("$files 会回到 Dou 改之前的样子。") },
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
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        QuietLine(if (undone) "已撤销对 $files 的改动" else "改了 $files", Icons.Outlined.Edit, Modifier.weight(1f, fill = false))
        var choosing by remember { mutableStateOf(false) }
        Box {
            LinkLike("查看") { if (item.changes.size == 1) open(NoteReference(item.changes[0])) else choosing = true }
            DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
                for (path in item.changes) {
                    DropdownMenuItem(text = { Text(path) }, onClick = {
                        choosing = false
                        open(NoteReference(path))
                    })
                }
            }
        }
        if (item.undoable && !undoing) LinkLike("撤销") { confirming = true }
    }
}

/** Something Dou did ("已加定时任务 · …"), said quietly in the flow of the conversation. */
@Composable
private fun EventLine(text: String) {
    QuietLine(text, Icons.Filled.Check, Modifier.fillMaxWidth())
}

@Composable
private fun QuietLine(text: String, icon: ImageVector, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Icon(icon, contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(13.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** An underlined word that acts, for actions inside a sentence-like line. */
@Composable
private fun LinkLike(text: String, action: () -> Unit) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium.copy(textDecoration = TextDecoration.Underline),
        fontWeight = FontWeight.Medium,
        color = Dou.colors.text,
        modifier = Modifier.clickable(role = Role.Button, onClick = action),
    )
}

@Composable
private fun Faint(text: String, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint, maxLines = maxLines, overflow = TextOverflow.Ellipsis)
}
