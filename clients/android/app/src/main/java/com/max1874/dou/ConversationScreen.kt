package com.max1874.dou

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/**
 * A row of the conversation: something Dou keeps, or a failure on this phone. A background task also has rows [later]: what
 * it asks ([said]) and how it ends, each where it was said.
 */
private class Entry(
    val id: String, val at: Long, val entrance: Item.Entrance, val item: Item?, val line: LocalLine?,
    val later: Boolean = false, val said: ThreadEntry? = null,
)

/**
 * Dou's one conversation, everything said from every entrance: one reading column that keeps to its end as replies
 * arrive, the time centred above whatever was said after a while, on another day or from another entrance, older pages
 * loading as the top comes near. The composer floats over its foot. Dou's face opens how this phone reaches him.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen() {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val online = conversation.connection == Conversation.Connection.Online
    // Said beside Dou's face only when he cannot be reached; connecting passes in a moment on every launch.
    val trouble = (conversation.connection as? Conversation.Connection.Offline)?.let { if (it.unpaired) "配对失效了" else "连不上" }
    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(
                        Modifier.clip(RoundedCornerShape(20.dp)).clickable { screens.open(Route.Account) }
                            .semantics(mergeDescendants = true) { contentDescription = "Dou" + (trouble?.let { " · $it" } ?: "") }
                            .padding(4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Face(32.dp, online)
                        if (trouble != null) Text(trouble, style = MaterialTheme.typography.bodyMedium, color = Tokens.danger.color)
                    }
                },
                actions = {
                    IconButton(onClick = { screens.open(Route.Search()) }) { Icon(Icons.Outlined.Search, "搜索") }
                    IconButton(onClick = { screens.open(Route.Schedule) }) { Icon(painterResource(R.drawable.ic_schedule), "定时任务") }
                },
                colors = TopAppBarDefaults.topAppBarColors(scrolledContainerColor = MaterialTheme.colorScheme.background),
            )
        },
        bottomBar = { Composer(Modifier.navigationBarsPadding().imePadding()) },
    ) { padding ->
        val rows = rows(conversation.items, screens.lines)
        if (rows.isEmpty()) {
            if (online) {
                Column(Modifier.fillMaxSize().padding(padding), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    Face(72.dp)
                    Text("Dou", Modifier.padding(top = 16.dp), style = MaterialTheme.typography.titleLarge)
                }
            } else if (conversation.connection == Conversation.Connection.Connecting) {
                // Unreachable is said once, beside Dou's face; connecting is a moment, so it is only a spinner.
                Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                }
            }
        } else {
            Rows(rows, padding)
        }
    }
}

// Max's answers are his own messages here, or were said in the thread.
private fun rows(items: List<Item>, lines: List<LocalLine>): List<Entry> = (items.flatMap { item ->
    listOf(Entry(item.id, item.at, item.entrance, item, null)) + if (!item.threaded) emptyList() else
        item.thread.filter { it.fromDou }.map { Entry("${item.id}-${it.at}", it.at, item.entrance, item, null, true, it) } +
            listOfNotNull(item.ended?.let { Entry("${item.id}-end", it, item.entrance, item, null, true) })
} + lines.map { Entry(it.id, it.at, Item.Entrance.APP, null, it) }).sortedBy { it.at }

@Composable
private fun Rows(rows: List<Entry>, padding: PaddingValues) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    // Reversed, so the newest row sits at the end and a reply growing there pushes older ones up rather than running off.
    val state = rememberLazyListState()
    val newestFirst = rows.asReversed()
    val newest = rows.last()
    LaunchedEffect(newest.id, conversation.sent) {
        // Follows a new row when Max was at the end, or when he just sent it from this phone; a message from another
        // entrance never pulls him away from what he is reading.
        if (state.firstVisibleItemIndex <= 1 || (conversation.sent != null && newest.item?.task == conversation.sent)) state.animateScrollToItem(0)
    }
    val nearTop by remember { derivedStateOf { state.layoutInfo.run { (visibleItemsInfo.lastOrNull()?.index ?: 0) >= totalItemsCount - 5 } } }
    LaunchedEffect(nearTop, rows.size, conversation.client) {
        if (nearTop) conversation.loadOlder()
    }
    LazyColumn(
        Modifier.fillMaxSize(),
        state = state,
        reverseLayout = true,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = padding.calculateTopPadding() + 16.dp, bottom = padding.calculateBottomPadding() + 16.dp),
        verticalArrangement = Arrangement.spacedBy(Tokens.exchangeGap, Alignment.Bottom),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        itemsIndexed(newestFirst, key = { _, row -> row.id }) { index, row ->
            Column(Modifier.widthIn(max = Tokens.column), verticalArrangement = Arrangement.spacedBy(Tokens.exchangeGap)) {
                if (resumes(row, newestFirst.getOrNull(index + 1))) TimeLine(row.at, row.entrance)
                val previous = newestFirst.getOrNull(index + 1)
                when {
                    // Under its own card or its last line, a task's words need not be quoted again.
                    row.later -> Later(row.item!!, row.said, quoted = previous?.item?.task != row.item.task)
                    row.item != null -> ItemView(row.item)
                    else -> Failure(row.line!!) { screens.lines.remove(row.line) }
                }
            }
        }
    }
}

/**
 * Whether the conversation picks up again at [row]: the first thing shown, a new day, an hour or more of quiet, or
 * something said from another entrance.
 */
private fun resumes(row: Entry, previous: Entry?) = row.at > 0 &&
    (previous == null || row.at.beijingDay() != previous.at.beijingDay() || row.at - previous.at >= 3_600_000 || row.entrance != previous.entrance)

/** When the conversation picked up again: "今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15". */
@Composable
private fun TimeLine(at: Long, entrance: Item.Entrance) {
    val (name, detail) = at.beijingDay().heading()
    val day = if (name == "今天" || name == "昨天") name else "$name $detail"
    Text(
        "$day ${at.clock()}" + (entrance.place?.let { " · $it" } ?: ""),
        Modifier.fillMaxWidth().semantics { heading() },
        style = MaterialTheme.typography.bodySmall,
        color = secondary,
        textAlign = TextAlign.Center,
    )
}

@Composable
private fun Failure(line: LocalLine, dismiss: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(R.drawable.ic_error), null, Modifier.size(16.dp), tint = Tokens.danger.color)
        Text(line.text, Modifier.weight(1f).padding(start = 6.dp), style = MaterialTheme.typography.bodySmall, color = Tokens.danger.color)
        IconButton(onClick = dismiss) { Icon(Icons.Outlined.Close, "关掉", Modifier.size(18.dp), tint = secondary) }
    }
}
