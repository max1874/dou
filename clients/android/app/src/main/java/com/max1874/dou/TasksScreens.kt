package com.max1874.dou

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** The tasks sent to the background, running or finished, newest first. */
@Composable
fun TasksScreen(tasks: List<Item>, back: () -> Unit, open: (Item) -> Unit) {
    Scaffold(topBar = { BackTopBar("后台任务", back) }) { padding ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
            items(tasks, key = { it.id }) { item ->
                ListItem(
                    headlineContent = { Text(item.prompt, maxLines = 2, overflow = TextOverflow.Ellipsis) },
                    supportingContent = {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            if (item.status == Item.Status.RUNNING) CircularProgressIndicator(Modifier.size(12.dp), strokeWidth = 1.5.dp)
                            Text("${item.status.label} · ${item.at.short()}")
                        }
                    },
                    modifier = Modifier.clickable { open(item) },
                )
            }
        }
        if (tasks.isEmpty()) Placeholder("后台没有任务")
    }
}

/** One task in full: what was asked, its status (and 停止 while it runs or waits), steps, reply, changes and sources. */
@Composable
fun TaskScreen(item: Item?, back: () -> Unit, open: (NoteReference) -> Unit, stop: suspend (Item) -> Unit) {
    Scaffold(topBar = { BackTopBar(item?.prompt?.lineSequence()?.first().orEmpty(), back) }) { padding ->
        // The conversation keeps only its recent tasks, so one opened earlier can drop out of it.
        if (item == null) Placeholder("这件事的记录已经不在了") else LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
            item { SectionHeader("问的") }
            item { SelectionContainer { ListItem(headlineContent = { Text(item.prompt) }) } }
            item { StatusRow(item, stop) }
            item { Fact("开始", item.at.short()) }
            if (item.steps.isNotEmpty()) {
                item { SectionHeader("步骤") }
                items(item.steps) { step ->
                    Text(step.label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
                }
            }
            if (item.text.isNotEmpty()) {
                item { SectionHeader("回复") }
                item { SelectionContainer { Markdown(item.text, Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) } }
            }
            if (item.changes.isNotEmpty()) {
                item { SectionHeader("改了的笔记") }
                items(item.changes) { path ->
                    ListItem(headlineContent = { Text(path) }, modifier = Modifier.clickable { open(NoteReference(path)) })
                }
            }
            if (item.citations.isNotEmpty()) {
                item { SectionHeader("出处") }
                items(item.citations) { citation ->
                    ListItem(
                        headlineContent = { Text(plainLine(citation.quote)) },
                        supportingContent = { Text(citation.source) },
                        modifier = Modifier.clickable { open(NoteReference(citation.path, citation.line)) },
                    )
                }
            }
        }
    }
}

/** The task's status, with 停止 while it runs or waits; the item event that follows takes the button away. */
@Composable
private fun StatusRow(item: Item, stop: suspend (Item) -> Unit) {
    val scope = rememberCoroutineScope()
    var stopping by remember(item.id) { mutableStateOf(false) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }
    ListItem(
        headlineContent = { Text("状态") },
        supportingContent = error?.let { { Text(it, color = MaterialTheme.colorScheme.error) } },
        trailingContent = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(item.status.label, style = MaterialTheme.typography.bodyLarge)
                if (item.isActive) {
                    Pill(if (stopping) "正在停止" else "停止", icon = R.drawable.ic_stop, enabled = !stopping) {
                        stopping = true
                        error = null
                        scope.launch {
                            try {
                                stop(item)
                            } catch (failure: CancellationException) {
                                throw failure
                            } catch (failure: Exception) {
                                error = failure.reason()
                                stopping = false
                            }
                        }
                    }
                }
            }
        },
    )
}
