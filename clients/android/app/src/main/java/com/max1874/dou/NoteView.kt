package com.max1874.dou

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException

/** A link into a note. Only citations carry the words the answer quoted, and the `source` that finds it after a rename. */
data class NoteReference(val path: String, val line: Int? = null, val quote: String? = null, val source: String? = null) {
    constructor(citation: Citation) : this(citation.path, citation.line, citation.quote, citation.source)

    /** The note's lines and the one to mark: the quoted words' line now, as dou-tool cite matches them, or why there is none. */
    fun resolve(text: String): NoteReading.Current {
        val lines = text.split("\n")
        val words = quote ?: return NoteReading.Current(lines, line)
        val matches = lines.indices.filter { words.isNotEmpty() && words in lines[it] }
        return when (matches.size) {
            1 -> NoteReading.Current(lines, matches[0] + 1)
            0 -> NoteReading.Current(lines, null, "现在的笔记里找不到这句话了。")
            else -> NoteReading.Current(lines, null, "现在的笔记里有多行包含这句话。")
        }
    }
}

sealed interface NoteReading {
    data class Current(val lines: List<String>, val line: Int?, val explanation: String? = null) : NoteReading
    data class Unavailable(val reason: String) : NoteReading
}

/**
 * A note, whole, as it reads rather than as it is typed, scrolled to the line an answer drew on, which carries the same
 * highlighter mark as in the conversation. When the line can no longer be found, the words quoted at the time stand
 * first, with why.
 */
@Composable
fun NoteView(reference: NoteReference) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val client = conversation.client
    var reading by remember(reference) { mutableStateOf<NoteReading?>(null) }
    var moved by remember(reference) { mutableStateOf<String?>(null) }
    LaunchedEffect(reference, client) {
        client ?: return@LaunchedEffect
        try {
            val note = client.note(reference)
            val unavailable = if (note.isNull("unavailable")) null else note.getString("unavailable")
            moved = note.getString("path").takeIf { it != reference.path && unavailable == null }
            reading = unavailable?.let(NoteReading::Unavailable) ?: reference.resolve(note.getString("text"))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            moved = null
            reading = NoteReading.Unavailable(if (reference.quote == null) error.reason() else "暂时打不开这条笔记。")
        }
    }
    Scaffold(topBar = { BackBar(reference.path.noteName, screens::back) }) { padding ->
        val inner = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)
        Column(inner) {
            moved?.let { Text("现在的位置：$it", Modifier.padding(horizontal = 16.dp, vertical = 6.dp), style = MaterialTheme.typography.bodySmall, color = secondary) }
            when (val current = reading) {
                is NoteReading.Current -> Document(reference, current)
                is NoteReading.Unavailable ->
                    if (reference.quote != null) Excerpt(reference.quote, current.reason) else Unavailable("打不开这条笔记", current.reason, painterResource(R.drawable.ic_doc))
                null -> when {
                    reference.quote != null -> Excerpt(reference.quote, if (client != null) "正在核对现在的笔记…" else "还没连上 Dou，暂时无法核对现在的笔记。")
                    client != null -> Unavailable(null)
                    else -> Unavailable("还没连上 Dou", "连上就会打开。", painterResource(R.drawable.ic_wifi_off))
                }
            }
        }
    }
}

@Composable
private fun Document(reference: NoteReference, reading: NoteReading.Current) {
    val list = rememberLazyListState()
    val excerpt = reading.explanation != null && reference.quote != null
    LaunchedEffect(reading) {
        val index = (reading.line ?: return@LaunchedEffect) - 1
        if (index !in reading.lines.indices) return@LaunchedEffect
        // Centred: scrolled to the top, then back by half of what is left of the screen.
        list.scrollToItem(index)
        val layout = list.layoutInfo
        val item = layout.visibleItemsInfo.firstOrNull { it.index == index } ?: return@LaunchedEffect
        list.scrollBy(item.offset - ((layout.viewportEndOffset - layout.viewportStartOffset - item.size) / 2f).coerceAtLeast(0f))
    }
    SelectionContainer {
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(vertical = 10.dp)) {
            if (excerpt) item {
                Excerpt(reference.quote, reading.explanation)
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
            itemsIndexed(reading.lines) { index, line -> NoteLine(index + 1, line, cited = index + 1 == reading.line) }
        }
    }
}

@Composable
private fun Excerpt(quote: String, reason: String) {
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("当时引用的原文", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium, color = secondary)
        Text(quote, style = MaterialTheme.typography.bodyLarge)
        Text(reason, style = MaterialTheme.typography.bodySmall, color = secondary)
    }
}

@Composable
private fun NoteLine(number: Int, line: String, cited: Boolean) {
    val (text, heading) = noteLine(line)
    val style = MaterialTheme.typography.bodyMedium.copy(fontWeight = if (heading) FontWeight.SemiBold else FontWeight.Normal)
    Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 16.dp, top = 3.dp, bottom = 3.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            "$number",
            Modifier.width(30.dp).padding(top = 2.dp),
            style = MaterialTheme.typography.bodySmall,
            color = if (cited) secondary else MaterialTheme.colorScheme.outline,
            textAlign = TextAlign.End,
        )
        if (cited) MarkedText(text, style, Modifier.weight(1f)) else Text(text, Modifier.weight(1f), style = style)
    }
}
