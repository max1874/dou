package com.max1874.dou

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun MailWatchScreen(conversation: Conversation, back: () -> Unit) {
    val topics = conversation.topics
    val client = conversation.client
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val topic = topics.firstOrNull { it.id == selected } ?: topics.singleOrNull()
    LaunchedEffect(topics) {
        if (topics.none { it.id == selected }) selected = topics.singleOrNull()?.id
    }
    val drafts = rememberSaveableStateHolder()
    var menu by remember { mutableStateOf(false) }
    var naming by rememberSaveable { mutableStateOf(false) }
    var name by rememberSaveable { mutableStateOf("") }
    var creating by remember { mutableStateOf(false) }
    var createError by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val beginNaming = { name = ""; createError = null; naming = true }

    Scaffold(topBar = { BackTopBar("新邮件提醒", back) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
            Box(Modifier.padding(horizontal = 12.dp)) {
                TextButton(onClick = { menu = true }) {
                    Text(topic?.name ?: "选择频道", Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Icon(Icons.Filled.ArrowDropDown, contentDescription = null)
                }
                DropdownMenu(menu, onDismissRequest = { menu = false }) {
                    topics.forEach { entry ->
                        DropdownMenuItem(text = { Text(entry.name) }, onClick = { selected = entry.id; menu = false })
                    }
                    if (topics.isNotEmpty()) HorizontalDivider()
                    DropdownMenuItem(text = { Text("新建频道…") }, enabled = client != null, onClick = { menu = false; beginNaming() })
                }
            }
            HorizontalDivider(color = Dou.colors.line)
            if (topic == null) {
                Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("先选一个频道", style = MaterialTheme.typography.titleMedium)
                    Detail("在频道里告诉 Dou 要留意哪个邮箱，新邮件提醒会出现在这里。")
                    if (topics.isEmpty()) TextButton(onClick = beginNaming, enabled = client != null) { Text("新建频道…") }
                    if (client == null) Detail("正在连接 Dou…")
                }
            } else drafts.SaveableStateProvider(topic.id) { MailChannel(topic.id, conversation) }
        }
    }
    if (naming) {
        AlertDialog(
            onDismissRequest = { if (!creating) naming = false },
            title = { Text("新建频道") },
            text = {
                Column {
                    OutlinedTextField(name, { name = it }, label = { Text("频道名称") }, singleLine = true, enabled = !creating)
                    createError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            },
            confirmButton = {
                TextButton(enabled = !creating && name.isNotBlank() && client != null, onClick = {
                    creating = true
                    scope.launch {
                        try {
                            selected = conversation.createTopic(name.trim()).id
                            naming = false
                        } catch (failure: CancellationException) { throw failure }
                        catch (failure: Exception) { createError = failure.reason() }
                        finally { creating = false }
                    }
                }) { Text("创建") }
            },
            dismissButton = { TextButton(onClick = { naming = false }, enabled = !creating) { Text("取消") } },
        )
    }
}

@Composable
private fun ColumnScope.MailChannel(topic: String, conversation: Conversation) {
    val client = conversation.client
    var draft by rememberSaveable { mutableStateOf("") }
    var pages by remember { mutableStateOf(emptyList<String>()) }
    val before = pages.lastOrNull()
    var watch by remember(before) { mutableStateOf<MailWatch?>(null) }
    var archived by remember { mutableStateOf(emptyList<Item>()) }
    val history by remember(topic) {
        derivedStateOf {
            val recent = conversation.items.filter { it.topic == topic && it.kind == Item.Kind.TASK }
            (archived + recent).associateBy { it.id }.values
                .sortedWith(compareByDescending<Item> { it.at }.thenByDescending { it.task }).take(20)
        }
    }
    var accounts by remember { mutableStateOf(emptyList<MailAccount>()) }
    var historyError by remember { mutableStateOf<String?>(null) }
    var accountError by remember { mutableStateOf<String?>(null) }
    var loadError by remember(before) { mutableStateOf<String?>(null) }
    var sendError by remember { mutableStateOf<String?>(null) }
    var sending by remember { mutableStateOf(false) }
    var revision by remember { mutableStateOf(0) }
    var retry by remember { mutableStateOf(0) }
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    LaunchedEffect(before) { list.scrollToItem(0) }

    LaunchedEffect(client, retry) {
        if (client == null) return@LaunchedEffect
        launch {
            try {
                val page = client.history(before = null, limit = 20, topic = topic)
                val live = conversation.items.mapTo(HashSet()) { it.id }
                archived = page.items.filter { it.topic == topic && it.kind == Item.Kind.TASK && it.id !in live }
                historyError = null
            } catch (failure: CancellationException) { throw failure }
            catch (failure: Exception) { historyError = failure.reason() }
        }
        try {
            accounts = client.mailAccounts()
            accountError = null
        } catch (failure: CancellationException) { throw failure }
        catch (failure: Exception) { accountError = failure.reason() }
    }
    LaunchedEffect(client, before, revision, retry) {
        if (client == null) return@LaunchedEffect
        while (true) {
            try {
                watch = client.mailWatch(topic, before)
                loadError = null
            } catch (failure: CancellationException) { throw failure }
            catch (failure: Exception) { loadError = failure.reason() }
            delay(6_000)
        }
    }
    LazyColumn(Modifier.fillMaxWidth().weight(1f), state = list, contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item { SectionTitle("提醒的邮箱") }
        if (watch == null && loadError == null && client != null) item { CircularProgressIndicator(Modifier.size(22.dp)) }
        if (watch?.subscriptions?.isEmpty() == true) item { Detail("还没有订阅邮箱。") }
        items(watch?.subscriptions.orEmpty(), key = { "account-" + it.account }) { sub ->
            Column {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(sub.email.ifBlank { sub.account }, Modifier.weight(1f))
                    Detail(if (sub.active) "已开启" else "已停用")
                }
                if (sub.status.isNotBlank()) Detail(sub.status)
            }
        }
        item { SectionTitle(if (before == null) "新邮件" else "较早的邮件") }
        if (watch?.messages?.isEmpty() == true) item { Detail("这个频道还没有新邮件。") }
        items(watch?.messages.orEmpty(), key = { "mail-" + it.id }) { mail ->
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(mail.subject.ifBlank { "（无主题）" }, fontWeight = FontWeight.Medium)
                Detail(mail.from)
                HorizontalDivider(Modifier.padding(top = 5.dp), color = Dou.colors.line)
            }
        }
        if (before != null || watch?.next != null) item {
            Row {
                if (before != null) TextButton(onClick = { pages = pages.dropLast(1) }) { Text("返回上一页") }
                watch?.next?.let { next -> TextButton(onClick = { pages = pages + next }) { Text("更早的提醒") } }
            }
        }
        if (history.isNotEmpty()) item { SectionTitle("最近和 Dou 说过") }
        items(history, key = { "task-" + it.id }) { item ->
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(item.words, fontWeight = FontWeight.Medium)
                Detail(item.text.ifEmpty { item.status.label })
            }
        }
        val errors = listOfNotNull(loadError, historyError, accountError).distinct()
        if (errors.isNotEmpty()) item {
            Column {
                errors.forEach { Text(it, color = MaterialTheme.colorScheme.error) }
                TextButton(onClick = { retry++ }, enabled = client != null) { Text("重试") }
            }
        }
    }
    HorizontalDivider(color = Dou.colors.line)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
        var choosing by remember { mutableStateOf(false) }
        if (accounts.isNotEmpty()) Box {
            TextButton(onClick = { choosing = true }, enabled = !sending && client != null && watch != null) { Text("选择邮箱") }
            DropdownMenu(choosing, onDismissRequest = { choosing = false }) {
                accounts.forEach { account ->
                    DropdownMenuItem(text = { Text(account.email) }, enabled = account.authorized, onClick = {
                        val active = watch?.subscriptions?.any { it.account == account.alias && it.active &&
                            (it.email.isEmpty() || it.email.equals(account.email, ignoreCase = true)) } == true
                        draft = if (active) "请停止在这里提醒我 ${account.email} 的新邮件。" else "请在这里提醒我 ${account.email} 的新邮件。"
                        choosing = false
                    })
                }
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(draft, { draft = it }, Modifier.weight(1f), placeholder = { Text("在这个频道和 Dou 说…") }, maxLines = 4)
            IconButton(enabled = draft.isNotBlank() && !sending && client != null, onClick = {
                val text = draft.trim()
                sending = true
                sendError = null
                scope.launch {
                    try {
                        conversation.send(text, topic = topic)
                        if (draft.trim() == text) draft = ""
                        revision++
                    } catch (failure: CancellationException) { throw failure }
                    catch (failure: Exception) { sendError = failure.reason() }
                    finally { sending = false }
                }
            }) { Icon(painterResource(R.drawable.ic_arrow_upward), contentDescription = "发送") }
        }
        sendError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        if (client == null) Detail("正在连接 Dou…")
    }
}

@Composable
private fun SectionTitle(title: String) {
    Text(title, Modifier.padding(top = 8.dp).semantics { heading() }, style = MaterialTheme.typography.titleSmall)
}

@Composable
private fun Detail(text: String) {
    Text(text, color = Dou.colors.sub, style = MaterialTheme.typography.bodyMedium)
}
