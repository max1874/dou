package com.max1874.dou

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private sealed interface NoteReading {
    data class Current(val lines: List<String>, val line: Int?, val mismatch: String? = null) : NoteReading
    data class Unavailable(val reason: String) : NoteReading
}

private fun NoteReference.resolve(text: String): NoteReading.Current {
    val lines = text.split("\n")
    val words = quote ?: return NoteReading.Current(lines, line)
    // Match the original Markdown, using the same case-sensitive, single-line rule as dou-tool cite.
    var found: Int? = null
    for ((index, source) in lines.withIndex()) {
        if (words.isEmpty() || !source.contains(words)) continue
        if (found != null) return NoteReading.Current(lines, null, "现在的笔记里有多行包含这句话。")
        found = index + 1
    }
    return if (found == null) NoteReading.Current(lines, null, "现在的笔记里找不到这句话了。") else NoteReading.Current(lines, found)
}

/**
 * A whole note with line numbers, over whatever screen opened it, scrolled to the line an answer drew on, which carries the
 * same highlighter mark as in the conversation. Lines show as they read, not as they are typed.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NoteSheet(reference: NoteReference, client: DouClient?, dismiss: () -> Unit) {
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var movedPath by remember(reference) { mutableStateOf<String?>(null) }
    var lastRead by remember(reference) { mutableStateOf<NoteReading.Current?>(null) }
    var reading by remember(reference, client) { mutableStateOf<NoteReading?>(null) }
    val current = reading as? NoteReading.Current
    val error = (reading as? NoteReading.Unavailable)?.reason
    val shown = current ?: lastRead?.takeIf { error == null }
    val quoteStatus = if (current != null) current.mismatch else error ?:
        if (client == null) "还没连上 Dou，暂时无法核对现在的笔记。" else "正在核对现在的笔记…"
    val list = rememberLazyListState()

    LaunchedEffect(reference, client) {
        client ?: return@LaunchedEffect
        try {
            val note = client.note(reference)
            if (note.has("unavailable")) {
                movedPath = null
                lastRead = null
                reading = NoteReading.Unavailable(note.getString("unavailable"))
                return@LaunchedEffect
            }
            movedPath = note.getString("path").takeIf { it != reference.path }
            val loaded = reference.resolve(note.getString("text"))
            lastRead = loaded
            reading = loaded
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            movedPath = null
            lastRead = null
            reading = NoteReading.Unavailable(if (reference.quote != null) "暂时打不开这条笔记。" else failure.reason())
        }
    }
    LaunchedEffect(current, shown) {
        if (reference.quote != null && quoteStatus != null) {
            list.scrollToItem(0)
            return@LaunchedEffect
        }
        val index = (current?.line ?: return@LaunchedEffect) - 1
        if (index !in current.lines.indices) return@LaunchedEffect
        list.scrollToItem(index)
        val layout = list.layoutInfo
        val item = layout.visibleItemsInfo.firstOrNull { it.index == index } ?: return@LaunchedEffect
        val centred = layout.viewportStartOffset + (layout.viewportEndOffset - layout.viewportStartOffset - item.size).coerceAtLeast(0) / 2
        list.scrollBy((item.offset - centred).toFloat())
    }

    ModalBottomSheet(onDismissRequest = dismiss, sheetState = sheet) {
        Row(Modifier.padding(start = 24.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(reference.path.noteName, style = MaterialTheme.typography.titleMedium)
                // The note's folder, if it is not at the top of ~/AI, and the cited line.
                val line = if (reference.quote == null) reference.line else current?.line
                val stale = if (reference.quote == null && current == null && shown != null) {
                    if (client == null) "已离线 · 上次读取的笔记" else "上次读取的笔记 · 正在重新读取…"
                } else null
                val subtitle = listOfNotNull(reference.path.folder.ifEmpty { null }, line?.takeIf { stale == null }?.let { "第 $it 行" }, stale).joinToString(" · ")
                if (subtitle.isNotEmpty()) {
                    Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            IconButton(onClick = { scope.launch { sheet.hide() }.invokeOnCompletion { dismiss() } }) {
                Icon(Icons.Filled.Close, contentDescription = "关闭")
            }
        }
        movedPath?.let {
            Text((if (client == null) "上次读取的位置：" else "现在的位置：") + it,
                modifier = Modifier.padding(horizontal = 24.dp, vertical = 6.dp),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        val missing = when {
            reference.quote != null || shown != null -> null
            error != null -> "打不开这条笔记" to error
            // Reconnecting: say so, rather than spin with no reason.
            client == null -> "还没连上 Dou" to "连上就会打开。"
            else -> null to null
        }
        PlaceholderOver(missing) {
            SelectionContainer {
                LazyColumn(state = list, modifier = Modifier.fillMaxSize()) {
                    if (reference.quote != null && quoteStatus != null) item {
                        SavedQuote(reference.quote, quoteStatus)
                        if (shown != null) {
                            Text(if (current == null) "上次读取的笔记" else "现在的笔记",
                                Modifier.padding(start = 24.dp, bottom = 8.dp), style = MaterialTheme.typography.titleSmall)
                        }
                    }
                    itemsIndexed(shown?.lines.orEmpty()) { index, line -> NoteLine(index + 1, line, cited = index + 1 == current?.line) }
                }
            }
        }
    }
}

@Composable
private fun SavedQuote(quote: String, reason: String) {
    Column(Modifier.padding(horizontal = 24.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("当时引用的原文", style = MaterialTheme.typography.titleSmall)
        Text(quote, style = MaterialTheme.typography.bodyLarge)
        Text(reason, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun NoteLine(number: Int, line: String, cited: Boolean) {
    val (text, heading) = noteLine(line)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics(mergeDescendants = true) { contentDescription = if (cited) "出处，第 $number 行：$line" else "第 $number 行：$line" },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            "$number",
            style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
            color = if (cited) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline,
            fontWeight = if (cited) FontWeight.SemiBold else FontWeight.Normal,
            textAlign = TextAlign.End,
            modifier = Modifier.widthIn(min = 24.dp).padding(top = 3.dp),
        )
        val style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 24.sp, fontWeight = if (heading) FontWeight.SemiBold else FontWeight.Normal)
        if (cited) MarkedText(text, style) else Text(text, style = style)
    }
}
