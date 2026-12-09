package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * The bubble of Max's message whose task went to the background, drawn as Lark draws a message with 话题回复: his words,
 * and under a rule how the thread stands, which opens it. What the task says later is said in the conversation where and
 * when it happens ([Later]), so the card repeats none of it.
 */
@Composable
fun ThreadCard(item: Item) {
    val screens = LocalScreens.current
    Column(
        Modifier.clip(RoundedCornerShape(Tokens.bubbleRadius)).background(Tokens.bubble.color)
            .clickable(onClickLabel = "打开话题", role = Role.Button) { item.task?.let { screens.open(Route.Thread(it)) } }
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (item.words.isNotEmpty()) {
            Text(item.words, style = MaterialTheme.typography.bodyLarge)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Standing(item)
            Icon(painterResource(R.drawable.ic_arrow_right), null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.outline)
        }
    }
}

/** How a background task stands: a filled dot while it waits for Max, a breathing one while it works. */
@Composable
private fun Standing(item: Item) {
    val state = when {
        item.asking != null -> "在等你回答"
        else -> when (item.status) {
            Item.Status.RUNNING -> item.events.lastOrNull() ?: item.steps.lastOrNull()?.label ?: "在做"
            Item.Status.QUEUED -> "排队中"
            Item.Status.DONE -> "做完了"
            Item.Status.STOPPED -> "已停止"
            Item.Status.UNFINISHED -> "没做完"
        }
    }
    val ink = if (item.asking != null) MaterialTheme.colorScheme.onSurface else secondary
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        when {
            item.asking != null -> Box(Modifier.size(7.dp).background(ink, CircleShape))
            item.isActive -> Box(Modifier.size(7.dp).breathing().background(secondary, CircleShape))
        }
        Text(
            if (item.thread.isEmpty()) state else "${item.thread.size} 条回复 · $state",
            style = MaterialTheme.typography.bodySmall, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * What a background task says later in the conversation, when it says it: a question for Max ([entry]), or how it ended,
 * under the line of Max's it belongs to unless that is right above.
 */
@Composable
fun Later(item: Item, entry: ThreadEntry?, quoted: Boolean) {
    val screens = LocalScreens.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (quoted) {
            Row(
                Modifier.clickable(onClickLabel = "打开话题") { item.task?.let { screens.open(Route.Thread(it)) } },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(Modifier.width(3.dp).height(13.dp).background(MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(2.dp)))
                Text(item.words, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(R.drawable.ic_arrow_right), null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.outline)
            }
        }
        if (entry != null) ReplyText(entry.text) else Answer(item)
    }
}

/**
 * 话题: a background task from Max's words on, as Lark lays a thread out. Who said each thing and when, without bubbles,
 * under 「N 条话题回复」; what the task did between them in small type; and, while it waits on Max, the field to answer it.
 */
@Composable
fun ThreadScreen(task: Int) {
    val screens = LocalScreens.current
    val conversation = LocalConversation.current
    val item = conversation.items.firstOrNull { it.task == task }
    var stopping by remember(task) { mutableStateOf(false) }
    Scaffold(
        topBar = { BackBar("话题", screens::back) },
        bottomBar = { if (item?.asking != null) Composer(Modifier.navigationBarsPadding().imePadding(), answering = item) },
    ) { padding ->
        item ?: return@Scaffold
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = padding.calculateTopPadding() + 8.dp, bottom = padding.calculateBottomPadding() + 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            item { Column(Modifier.widthIn(max = Tokens.column)) { Speaker(false, item.at) { Text(item.words, style = MaterialTheme.typography.bodyLarge) } } }
            item {
                Row(Modifier.widthIn(max = Tokens.column).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(if (item.thread.isEmpty()) "暂无回复" else "${item.thread.size} 条话题回复", style = MaterialTheme.typography.labelSmall, color = secondary)
                    HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.outlineVariant)
                }
            }
            items(parts(item)) { part ->
                Column(Modifier.widthIn(max = Tokens.column).fillMaxWidth()) {
                    when (part) {
                        is Part.Steps -> Column(Modifier.padding(start = 38.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (step in part.steps) Text(step.label, style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                        }
                        is Part.Said -> Speaker(part.entry.fromDou, part.entry.at) { ReplyText(part.entry.text) }
                        Part.End -> when {
                            !item.isActive -> Speaker(true, item.ended) { Answer(item) }
                            item.asking == null -> Speaker(true, null) {
                                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Box(Modifier.weight(1f)) { Standing(item) }
                                    Text(
                                        if (stopping) "正在停止" else "停止",
                                        Modifier.clickable(enabled = !stopping, role = Role.Button) {
                                            stopping = true
                                            screens.attempt(failed = { stopping = false }) {
                                                conversation.stop(item)
                                                stopping = false
                                            }
                                        },
                                        style = MaterialTheme.typography.bodySmall,
                                        color = secondary,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private sealed interface Part {
    class Steps(val steps: List<Step>) : Part
    class Said(val entry: ThreadEntry) : Part
    data object End : Part
}

/** The steps in runs, broken where something was said. */
private fun parts(item: Item): List<Part> {
    val parts = mutableListOf<Part>()
    var start = 0
    for (entry in item.thread) {
        val cut = entry.after.coerceAtMost(item.steps.size)
        if (cut > start) parts += Part.Steps(item.steps.subList(start, cut))
        start = maxOf(start, cut)
        parts += Part.Said(entry)
    }
    if (item.steps.size > start) parts += Part.Steps(item.steps.subList(start, item.steps.size))
    return parts + Part.End
}

/** One thing said in a thread: who said it and when, then what. */
@Composable
private fun Speaker(dou: Boolean, at: Long?, content: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (dou) {
            Face(28.dp)
        } else {
            Box(Modifier.size(28.dp).background(Tokens.bubble.color, CircleShape), contentAlignment = Alignment.Center) {
                Text("你", style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Medium)
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(if (dou) "Dou" else "你", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold)
                if (at != null) Text(at.clock(), style = MaterialTheme.typography.bodySmall, color = secondary)
            }
            content()
        }
    }
}
