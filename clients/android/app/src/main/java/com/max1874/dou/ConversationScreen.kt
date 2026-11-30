package com.max1874.dou

import androidx.compose.animation.Crossfade
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

/**
 * Dou's one conversation, whichever entrance each message came from. Over it only Dou's face, which opens his page (what he
 * is doing, today, what comes next), and the schedule.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(conversation: Conversation, screens: Screens, open: (NoteReference) -> Unit) {
    val scope = rememberCoroutineScope()
    val feedback = remember(scope) { Feedback(scope) }
    val colors = Dou.colors
    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    val trouble = trouble(conversation.connection)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = { screens.push(Route.Dou) }, Modifier.semantics { contentDescription = "Dou" + (trouble?.let { " · $it" } ?: "") }) {
                            Logo(32.dp, online = conversation.connection == Conversation.Connection.Online)
                        }
                        // Dou's page is behind his face, so a connection in trouble also says so here.
                        Presence(trouble) { Text(it, style = MaterialTheme.typography.bodySmall, color = colors.sub) }
                    }
                },
                actions = {
                    IconButton(onClick = { screens.push(Route.Jobs) }) {
                        Icon(painterResource(R.drawable.ic_schedule), contentDescription = "定时任务", modifier = Modifier.padding(2.dp))
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.win, scrolledContainerColor = colors.win),
            )
        },
        // The composer below takes the bottom insets itself, so it can ride on the keyboard.
        contentWindowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal),
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            Box(Modifier.weight(1f)) {
                Messages(
                    conversation,
                    screens,
                    { item, failed -> feedback.run(failed) { conversation.undo(item) } },
                    { item, failed -> feedback.run(failed) { conversation.send(item.prompt, item.topic) } },
                    open,
                )
                Crossfade(conversation.connection.takeIf { conversation.items.isEmpty() }, animationSpec = Motion.PRESENCE.spec(), label = "empty") { connection ->
                    when (connection) {
                        null -> {}
                        Conversation.Connection.Connecting -> Placeholder(null)
                        // An empty conversation is the one place Dou's portrait shows large.
                        Conversation.Connection.Online -> Column(
                            Modifier.fillMaxSize(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center,
                        ) {
                            Logo(80.dp)
                            Text("Dou", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(top = 14.dp))
                            Text("跟 Dou 说点什么，或者让它记下来。", style = MaterialTheme.typography.bodyMedium, color = colors.sub, modifier = Modifier.padding(top = 6.dp))
                        }
                        is Conversation.Connection.Offline -> Placeholder("连不上 Dou", if (connection.unpaired) "到主 Mac 上重新配对。" else "正在重连。")
                    }
                }
            }
            Composer(conversation, feedback, Modifier.navigationBarsPadding().imePadding())
        }
    }
}

/** The connection in a word or two when it is not up; null when it is. */
private fun trouble(connection: Conversation.Connection) = when (connection) {
    Conversation.Connection.Online -> null
    Conversation.Connection.Connecting -> "正在连接…"
    is Conversation.Connection.Offline -> if (connection.unpaired) "配对失效了" else "连不上"
}

@Composable
private fun Messages(
    conversation: Conversation,
    screens: Screens,
    undo: (Item, () -> Unit) -> Unit,
    retry: (Item, () -> Unit) -> Unit,
    open: (NoteReference) -> Unit,
) {
    // Reversed, so the newest item sits at the bottom and a reply growing there pushes older ones up instead of running
    // off screen.
    val state = rememberLazyListState()
    val newestFirst = conversation.items.asReversed()
    val newest = conversation.items.lastOrNull()
    LaunchedEffect(newest?.id, conversation.sent) {
        // Follow a new item when Max was reading the newest one, or when he just sent it from this phone; a message from
        // another entrance never pulls him away from what he is reading.
        val sent = conversation.sent
        if (state.firstVisibleItemIndex <= 1 || (sent != null && newest?.task == sent)) state.animateScrollToItem(0)
    }
    // A row of 今天 on Dou's page asked for an item.
    LaunchedEffect(screens.revealing) {
        val id = screens.revealing ?: return@LaunchedEffect
        val index = newestFirst.indexOfFirst { it.id == id }
        if (index >= 0) state.animateScrollToItem(index)
        screens.revealing = null
    }
    // Older conversation loads as Max nears the oldest item shown, page after page while the list is still short of it.
    val nearOldest by remember {
        derivedStateOf { state.layoutInfo.run { (visibleItemsInfo.lastOrNull()?.index ?: 0) >= totalItemsCount - 5 } }
    }
    LaunchedEffect(nearOldest, conversation.items.size, conversation.client) {
        if (nearOldest) conversation.loadOlder()
    }
    val jobs = conversation.schedule?.jobs.orEmpty()
    LazyColumn(
        state = state,
        reverseLayout = true,
        verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.Bottom),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 10.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        itemsIndexed(newestFirst, key = { _, item -> item.id }) { index, item ->
            // An item brings the time line above it, so the list still follows items.
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (resumes(item, newestFirst.getOrNull(index + 1))) TimeLine(item)
                ItemView(item, jobs, undo, open, retry) { conversation.imageBytes(it) }
            }
        }
    }
}

/**
 * Whether the conversation picks up again at [item]: the first thing shown, a new day, an hour or more of quiet, or
 * something said from another entrance.
 */
private fun resumes(item: Item, previous: Item?) = item.at > 0 &&
    (previous == null || item.at.beijingDay() != previous.at.beijingDay() || item.at - previous.at >= 3_600_000 || item.entrance != previous.entrance)

/** When the conversation picked up again, centred above it: "今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15". */
@Composable
private fun TimeLine(item: Item) {
    val (name, detail) = item.at.beijingDay().heading()
    Text(
        buildAnnotatedString {
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(name) }
            if (name != "今天" && name != "昨天") append(" $detail")
            append(" ${item.at.clock()}")
            item.entrance.place?.let { append(" · $it") }
        },
        Modifier.fillMaxWidth().padding(top = 6.dp).semantics { heading() },
        style = MaterialTheme.typography.bodySmall,
        color = Dou.colors.faint,
        textAlign = TextAlign.Center,
    )
}
