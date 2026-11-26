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

/**
 * A whole note with line numbers, over whatever screen opened it, scrolled to the line an answer drew on, which carries the
 * same highlighter mark as in the conversation. Lines show as they read, not as they are typed.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NoteSheet(reference: NoteReference, client: DouClient?, dismiss: () -> Unit) {
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var lines by remember(reference) { mutableStateOf<List<String>?>(null) }
    var error by remember(reference) { mutableStateOf<String?>(null) }
    val list = rememberLazyListState()

    LaunchedEffect(reference, client) {
        client ?: return@LaunchedEffect
        try {
            lines = client.note(reference.path).split("\n")
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            error = failure.reason()
        }
    }
    LaunchedEffect(lines) {
        val index = (reference.line ?: return@LaunchedEffect) - 1
        if (index !in lines.orEmpty().indices) return@LaunchedEffect
        list.scrollToItem(index)
        // scrollToItem puts the line at the top; centre it instead.
        val item = list.layoutInfo.visibleItemsInfo.firstOrNull { it.index == index } ?: return@LaunchedEffect
        list.scrollBy(-(list.layoutInfo.viewportSize.height - item.size) / 2f)
    }

    ModalBottomSheet(onDismissRequest = dismiss, sheetState = sheet) {
        Row(Modifier.padding(start = 24.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(reference.path.noteName, style = MaterialTheme.typography.titleMedium)
                // The note's folder, if it is not at the top of ~/AI, and the cited line.
                val subtitle = listOfNotNull(reference.path.folder.ifEmpty { null }, reference.line?.let { "第 $it 行" }).joinToString(" · ")
                if (subtitle.isNotEmpty()) {
                    Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            IconButton(onClick = { scope.launch { sheet.hide() }.invokeOnCompletion { dismiss() } }) {
                Icon(Icons.Filled.Close, contentDescription = "关闭")
            }
        }
        val missing = when {
            error != null -> "打不开这条笔记" to error
            // Reconnecting: say so, rather than spin with no reason.
            client == null -> "还没连上 Dou" to "连上就会打开。"
            lines == null -> null to null
            else -> null
        }
        PlaceholderOver(missing) {
            SelectionContainer {
                LazyColumn(state = list, modifier = Modifier.fillMaxSize()) {
                    itemsIndexed(lines.orEmpty()) { index, line -> NoteLine(index + 1, line, cited = index + 1 == reference.line) }
                }
            }
        }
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
