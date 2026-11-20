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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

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

/** One task in full: its steps, status, reply and changes. */
@Composable
fun TaskScreen(item: Item?, back: () -> Unit, open: (NoteReference) -> Unit) {
    Scaffold(topBar = { BackTopBar("任务 #${item?.task ?: ""}", back) }) { padding ->
        // The conversation keeps only its recent tasks, so one opened earlier can drop out of it.
        if (item == null) Placeholder("这件事的记录已经不在了") else LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
            item { SectionHeader("问的") }
            item { SelectionContainer { ListItem(headlineContent = { Text(item.prompt) }) } }
            item { Fact("状态", item.status.label) }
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
                if (item.commit.isNotEmpty()) item { Footnote(item.commit) }
            }
            if (item.citations.isNotEmpty()) {
                item { SectionHeader("引用") }
                items(item.citations) { citation ->
                    ListItem(
                        headlineContent = { Text("${citation.path}:${citation.line}") },
                        supportingContent = { Text(citation.quote) },
                        modifier = Modifier.clickable { open(NoteReference(citation.path, citation.line)) },
                    )
                }
            }
        }
    }
}
