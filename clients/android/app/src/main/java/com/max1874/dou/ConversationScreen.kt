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
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.time.LocalDate

/** Dou's one conversation, whichever entrance each message came from, read as one dated record. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(conversation: Conversation, push: (Route) -> Unit, open: (NoteReference) -> Unit) {
    val scope = rememberCoroutineScope()
    val feedback = remember(scope) { Feedback(scope) }
    val colors = Dou.colors
    Scaffold(
        topBar = {
            // No title over the conversation (`DESIGN.md`): Dou's face, which holds the connection and the
            // background tasks, and the schedule.
            TopAppBar(
                title = {
                    Box {
                        var menu by remember { mutableStateOf(false) }
                        IconButton(onClick = { menu = true }, Modifier.semantics { contentDescription = "Dou · ${status(conversation)}" }) {
                            Logo(32.dp, online = conversation.connection == Conversation.Connection.Online)
                        }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text("Dou · ${status(conversation)}", color = colors.sub) }, onClick = {}, enabled = false)
                            DropdownMenuItem(text = { Text("后台任务") }, onClick = {
                                menu = false
                                push(Route.Tasks)
                            })
                            DropdownMenuItem(text = { Text("连接") }, onClick = {
                                menu = false
                                push(Route.Settings)
                            })
                        }
                    }
                },
                actions = {
                    IconButton(onClick = { push(Route.Jobs) }) {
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
                        // The reason sits above the composer, with the other errors.
                        is Conversation.Connection.Offline -> Placeholder("连不上 Dou", if (connection.unpaired) "到主 Mac 上重新配对。" else "正在重连。")
                    }
                }
            }
            Composer(conversation, feedback, { push(Route.Tasks) }, { push(Route.Settings) }, Modifier.navigationBarsPadding().imePadding())
        }
    }
}

@Composable
private fun Messages(conversation: Conversation, undo: (Item, () -> Unit) -> Unit, retry: (Item, () -> Unit) -> Unit, open: (NoteReference) -> Unit) {
    // Reversed, so the newest item sits at the bottom and a reply growing there pushes older ones up instead of running
    // off screen.
    val state = rememberLazyListState()
    val newest = conversation.items.lastOrNull()
    LaunchedEffect(newest?.id, conversation.sent) {
        // Follow a new item when Max was reading the newest one, or when he just sent it from this phone; a message from
        // another entrance never pulls him away from what he is reading.
        val sent = conversation.sent
        if (state.firstVisibleItemIndex <= 1 || (sent != null && newest?.task == sent)) state.animateScrollToItem(0)
    }
    // Older conversation loads as Max nears the oldest item shown, page after page while the list is still short of it.
    val nearOldest by remember {
        derivedStateOf { state.layoutInfo.run { (visibleItemsInfo.lastOrNull()?.index ?: 0) >= totalItemsCount - 5 } }
    }
    LaunchedEffect(nearOldest, conversation.items.size, conversation.client) {
        if (nearOldest) conversation.loadOlder()
    }
    LazyColumn(
        state = state,
        reverseLayout = true,
        verticalArrangement = Arrangement.spacedBy(32.dp, Alignment.Bottom),
        contentPadding = PaddingValues(start = 22.dp, end = 22.dp, top = 16.dp, bottom = 10.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        val newestFirst = conversation.items.asReversed()
        itemsIndexed(newestFirst, key = { _, item -> item.id }) { index, item ->
            // An item brings the heading of the day it opens, so the list still follows items.
            val day = item.at.beijingDay()
            Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
                if (item.at > 0 && newestFirst.getOrNull(index + 1)?.at?.beijingDay() != day) DayHeading(day)
                ItemView(item, undo, open, retry) { conversation.imageBytes(it) }
            }
        }
    }
}

/** A day of the conversation begins: its name, then a rule to the edge. */
@Composable
private fun DayHeading(day: LocalDate) {
    val (name, detail) = day.heading()
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(name, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold, color = Dou.colors.text)
        Text(detail, style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint)
        HorizontalDivider(Modifier.weight(1f).padding(start = 6.dp), color = Dou.colors.line)
    }
}

private fun status(conversation: Conversation) = when (val connection = conversation.connection) {
    Conversation.Connection.Connecting -> "正在连接…"
    Conversation.Connection.Online ->
        if (conversation.feishu) "在线 · 飞书已开" else "在线 · 飞书没开"
    is Conversation.Connection.Offline -> if (connection.unpaired) "配对失效" else "连不上 · 正在重连"
}
