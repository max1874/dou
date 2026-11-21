package com.max1874.dou

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Dou's one conversation, whichever entrance each message came from. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(conversation: Conversation, push: (Route) -> Unit, open: (NoteReference) -> Unit) {
    val scope = rememberCoroutineScope()
    val feedback = remember(scope) { Feedback(scope) }
    val colors = Dou.colors
    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Logo(36.dp, online = conversation.connection == Conversation.Connection.Online)
                        Column {
                            Text("Dou", style = MaterialTheme.typography.titleLarge)
                            Text(status(conversation), style = MaterialTheme.typography.bodySmall, color = colors.sub)
                        }
                    }
                },
                actions = {
                    IconButton(onClick = { push(Route.Jobs) }) {
                        Icon(painterResource(R.drawable.ic_schedule), contentDescription = "定时任务", modifier = Modifier.padding(2.dp))
                    }
                    IconButton(onClick = { push(Route.Tasks) }) {
                        val active = conversation.tasks.count { it.isActive }
                        BadgedBox(badge = {
                            if (active > 0) {
                                Badge(containerColor = colors.accent, contentColor = colors.onAccent) {
                                    Text("$active", fontSize = 10.sp, fontWeight = FontWeight.Bold)
                                }
                            }
                        }) {
                            Icon(painterResource(R.drawable.ic_tasks), contentDescription = "后台任务")
                        }
                    }
                    Box {
                        var menu by remember { mutableStateOf(false) }
                        IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, contentDescription = "更多") }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text("连接设置") }, onClick = {
                                menu = false
                                push(Route.Settings)
                            })
                        }
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.win, scrolledContainerColor = colors.win),
            )
        },
        // The composer below takes the bottom insets itself, so it can ride on the keyboard.
        contentWindowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal),
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.line.copy(alpha = 0.6f))
            Box(Modifier.weight(1f)) {
                Messages(conversation, { item -> feedback.run { conversation.undo(item) } }, open)
                if (conversation.items.isEmpty()) {
                    when (conversation.connection) {
                        Conversation.Connection.Connecting -> Placeholder(null)
                        Conversation.Connection.Online -> Placeholder("还没跟 Dou 说过话", "问 Dou 一件事，或者让它记下点什么。")
                        // The reason sits above the composer, with the other errors.
                        is Conversation.Connection.Offline -> Placeholder("连不上 Dou", "正在重连。")
                    }
                }
            }
            Composer(conversation, feedback, Modifier.navigationBarsPadding().imePadding())
        }
    }
}

@Composable
private fun Messages(conversation: Conversation, undo: (Item) -> Unit, open: (NoteReference) -> Unit) {
    // Reversed, so the newest item sits at the bottom and a reply growing there pushes older ones up instead of running
    // off screen.
    val state = rememberLazyListState()
    val newest = conversation.items.lastOrNull()
    LaunchedEffect(newest?.id) {
        // Follow a new item when Max was reading the newest one, or when it is his own message.
        if (state.firstVisibleItemIndex <= 1 || newest?.entrance == Item.Entrance.APP) state.animateScrollToItem(0)
    }
    LazyColumn(
        state = state,
        reverseLayout = true,
        verticalArrangement = Arrangement.spacedBy(36.dp, Alignment.Bottom),
        contentPadding = PaddingValues(start = 22.dp, end = 22.dp, top = 16.dp, bottom = 10.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(conversation.items.asReversed(), key = { it.id }) { item ->
            ItemView(item, undo, open) { conversation.imageBytes(it) }
        }
    }
}

private fun status(conversation: Conversation) = when (conversation.connection) {
    Conversation.Connection.Connecting -> "连接中…"
    Conversation.Connection.Online ->
        (if (conversation.feishu) "在线 · 飞书已开" else "在线 · 飞书未开") + if (conversation.client?.relayed == true) " · 经中转" else ""
    is Conversation.Connection.Offline -> "离线 · 正在重连"
}
