package com.max1874.dou

import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A note to show, at a line when one is cited. */
data class NoteReference(val path: String, val line: Int? = null)

/**
 * One entry of the conversation, its parts 16 dp apart as in the mockup: Max's message in a bubble, Dou's reply beneath
 * it without one, the event lines its changes caused, and the card for the notes it changed. Notices and a scheduled
 * job's message were not Max's, so they are centred event lines.
 */
@Composable
fun ItemView(item: Item, undo: (Item) -> Unit, open: (NoteReference) -> Unit, loadImage: suspend (String) -> ByteArray? = { null }) {
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (item.kind == Item.Kind.NOTICE) {
            // A reminder the schedule sent, or a job an app paused, resumed or deleted, worded by the service.
            EventLine(if (item.entrance == Item.Entrance.SCHEDULE) "定时提醒 · ${item.text} · ${item.at.short()}" else item.text)
        } else {
            if (item.entrance == Item.Entrance.SCHEDULE) EventLine("${item.prompt} · ${item.at.short()}") else Prompt(item, loadImage)
            Reply(item, open)
            for (event in item.events) EventLine(event)
            if (item.changes.isNotEmpty()) ChangeCard(item, { undo(item) }, open)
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
            Text(quote.line, style = MaterialTheme.typography.labelMedium, color = Dou.colors.sub, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(0.78f), textAlign = TextAlign.End)
        }
        if (item.ownImages.isNotEmpty()) {
            FlowRow(
                modifier = Modifier.fillMaxWidth(0.78f),
                horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                for (name in item.ownImages) {
                    MessageImageThumbnail(name, loadImage)
                }
            }
        }
        if (item.prompt.isNotEmpty()) {
            Box(Modifier.fillMaxWidth(0.78f), contentAlignment = Alignment.CenterEnd) {
                SelectionContainer {
                    Text(
                        item.prompt,
                        style = MaterialTheme.typography.bodyMedium,
                        color = Dou.colors.userText,
                        modifier = Modifier
                            .background(Dou.colors.user, RoundedCornerShape(18.dp))
                            .padding(horizontal = 14.dp, vertical = 9.dp),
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
                .border(1.dp, Dou.colors.line, shape),
        )
        failed -> Text(
            "图片不可用",
            style = MaterialTheme.typography.bodySmall,
            color = Dou.colors.sub,
            modifier = Modifier
                .background(Dou.colors.card, RoundedCornerShape(10.dp))
                .border(1.dp, Dou.colors.line, RoundedCornerShape(10.dp))
                .padding(horizontal = 10.dp, vertical = 8.dp),
        )
        else -> Box(
            Modifier.size(110.dp, 84.dp)
                .background(Dou.colors.card, shape)
                .border(1.dp, Dou.colors.line, shape),
            contentAlignment = Alignment.Center,
        ) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Dou.colors.sub)
        }
    }
}

@Composable
private fun Reply(item: Item, open: (NoteReference) -> Unit) {
    Column {
        when (item.status) {
            Item.Status.RUNNING -> Thinking(item)
            Item.Status.QUEUED -> Faint("排队中")
            else -> if (item.steps.isNotEmpty()) Steps(item)
        }
        if (item.text.isNotEmpty()) {
            val unfinished = item.status == Item.Status.UNFINISHED
            CompositionLocalProvider(LocalContentColor provides if (unfinished) Dou.colors.sub else Dou.colors.text) {
                SelectionContainer { Markdown(if (unfinished) "未完成：${item.text}" else item.text, Modifier.padding(top = 6.dp)) }
            }
        }
        if (item.status == Item.Status.STOPPED) Faint("已停止", Modifier.padding(top = 6.dp))
        if (item.citations.isNotEmpty() || item.links.isNotEmpty()) Citations(item.citations, item.links, open)
    }
}

/** While Dou works on a task: the small logo, three dots and what it is doing now. */
@Composable
private fun Thinking(item: Item) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Logo(26.dp)
        Dots()
        Faint(if (item.background) "已转到后台" else item.steps.lastOrNull()?.label ?: "正在想…", maxLines = 1)
    }
}

@Composable
private fun Dots() {
    val phase by rememberInfiniteTransition(label = "dots")
        .animateFloat(0f, 3f, infiniteRepeatable(tween(1200, easing = LinearEasing)), label = "phase")
    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        repeat(3) { index ->
            Box(Modifier.size(5.dp).alpha(if (phase.toInt() == index) 1f else 0.4f).background(Dou.colors.faint, CircleShape))
        }
    }
}

/** A finished task's tool steps, folded into "▸ 查了 N 处笔记 · 13.7 s" that opens them. */
@Composable
private fun Steps(item: Item) {
    var expanded by rememberSaveable(item.id) { mutableStateOf(false) }
    val angle by animateFloatAsState(if (expanded) 90f else 0f, label = "triangle")
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(
            Modifier.clickable { expanded = !expanded }.semantics { contentDescription = "${item.stepsLine}，${if (expanded) "收起" else "展开"}" },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Icon(painterResource(R.drawable.ic_arrow_right), null, tint = Dou.colors.faint, modifier = Modifier.size(12.dp).rotate(angle))
            Faint(item.stepsLine)
        }
        AnimatedVisibility(expanded) {
            Column(Modifier.padding(start = 14.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                for (step in item.steps) Faint(step.label, maxLines = 2)
            }
        }
    }
}

/** The quoted sources as capsules that open the note at the line, the first outlined in ink; then the web pages the
 * answer cites, as their sites, opening the browser. */
@Composable
private fun Citations(citations: List<Citation>, links: List<WebLink>, open: (NoteReference) -> Unit) {
    val uris = LocalUriHandler.current
    FlowRow(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        citations.forEachIndexed { index, citation ->
            // A citation from the same note as the one before it shows only its line.
            val samePath = index > 0 && citations[index - 1].path == citation.path
            Chip(
                if (samePath) ":${citation.line}" else "${citation.path.fileName}:${citation.line}",
                "引用 ${citation.path} 第 ${citation.line} 行：${citation.quote}",
                outlined = index == 0,
            ) { open(NoteReference(citation.path, citation.line)) }
        }
        for (link in links) Chip(link.site, "网页 ${link.title}", icon = R.drawable.ic_globe) { runCatching { uris.openUri(link.url) } }
    }
}

@Composable
private fun Chip(label: String, description: String, outlined: Boolean = false, icon: Int? = null, onClick: () -> Unit) {
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        Surface(
            onClick = onClick,
            shape = CircleShape,
            color = Dou.colors.chip,
            border = BorderStroke(1.dp, if (outlined) Dou.colors.text else Dou.colors.line),
            modifier = Modifier.semantics { contentDescription = description },
        ) {
            Row(Modifier.padding(horizontal = 10.dp, vertical = 3.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (icon != null) Icon(painterResource(icon), null, tint = Dou.colors.sub, modifier = Modifier.size(12.dp))
                Text(label, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

/** The notes a task changed, what became of them in git, and the way back while there is one. */
@Composable
private fun ChangeCard(item: Item, undo: () -> Unit, open: (NoteReference) -> Unit) {
    Row(
        Modifier.fillMaxWidth()
            .background(Dou.colors.card, RoundedCornerShape(14.dp))
            .border(1.dp, Dou.colors.line, RoundedCornerShape(14.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(Icons.Outlined.Edit, contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(16.dp))
        Column(Modifier.weight(1f)) {
            Text(
                item.changes.joinToString("、") { it.fileName },
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (item.commit.isNotEmpty()) Text(item.commit, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub)
        }
        // Several notes: 查看 asks which.
        var choosing by remember { mutableStateOf(false) }
        Box {
            Pill("查看") { if (item.changes.size == 1) open(NoteReference(item.changes[0])) else choosing = true }
            DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
                for (path in item.changes) {
                    DropdownMenuItem(text = { Text(path) }, onClick = {
                        choosing = false
                        open(NoteReference(path))
                    })
                }
            }
        }
        if (item.undoable) Pill("撤销", action = undo)
    }
}

/** Something that happened rather than something said, centred and grey. */
@Composable
private fun EventLine(text: String) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(painterResource(R.drawable.ic_schedule), contentDescription = null, tint = Dou.colors.sub, modifier = Modifier.size(12.dp))
        Text(
            text,
            style = MaterialTheme.typography.bodySmall,
            color = Dou.colors.sub,
            textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f, fill = false),
        )
    }
}

@Composable
private fun Faint(text: String, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint, maxLines = maxLines, overflow = TextOverflow.Ellipsis)
}
