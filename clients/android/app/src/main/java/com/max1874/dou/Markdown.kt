package com.max1874.dou

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

/** A reply's Markdown: paragraphs, headings, lists and code blocks, each with its inline bold, italic, code and links. */
@Composable
fun Markdown(text: String, modifier: Modifier = Modifier) {
    val blocks = remember(text) { Block.parse(text) }
    val body = MaterialTheme.typography.bodyLarge
    val code = SpanStyle(fontFamily = FontFamily.Monospace, background = MaterialTheme.colorScheme.surfaceContainerHigh)
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (block in blocks) {
            when (block) {
                is Block.Paragraph -> Text(inline(block.text, code), style = body)
                is Block.Heading -> Text(inline(block.text, code), style = MaterialTheme.typography.titleMedium)
                is Block.Bullets -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    for ((marker, item) in block.items) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(marker, style = body)
                            Text(inline(item, code), style = body)
                        }
                    }
                }
                is Block.Code -> Surface(
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        block.text,
                        style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                        modifier = Modifier.padding(10.dp),
                    )
                }
            }
        }
    }
}

private sealed interface Block {
    data class Paragraph(val text: String) : Block
    data class Heading(val text: String) : Block
    data class Bullets(val items: List<Pair<String, String>>) : Block
    data class Code(val text: String) : Block

    companion object {
        private val heading = Regex("#{1,6}\\s+(.+)")
        private val bullet = Regex("([-*+]|\\d+[.)])\\s+(.+)")

        fun parse(text: String): List<Block> {
            val blocks = mutableListOf<Block>()
            val paragraph = mutableListOf<String>()
            var code: MutableList<String>? = null
            fun flush() {
                if (paragraph.isNotEmpty()) blocks += Paragraph(paragraph.joinToString("\n"))
                paragraph.clear()
            }
            for (line in text.split("\n")) {
                val trimmed = line.trim()
                val fenced = code
                when {
                    trimmed.startsWith("```") -> if (fenced != null) {
                        blocks += Code(fenced.joinToString("\n"))
                        code = null
                    } else {
                        flush()
                        code = mutableListOf()
                    }
                    fenced != null -> fenced += line
                    trimmed.isEmpty() -> flush()
                    else -> {
                        val title = heading.matchEntire(trimmed)
                        val item = bullet.matchEntire(trimmed)
                        if (title != null) {
                            flush()
                            blocks += Heading(title.groupValues[1])
                        } else if (item != null) {
                            flush()
                            val marker = item.groupValues[1].takeIf { it.first().isDigit() } ?: "•"
                            val entry = marker to item.groupValues[2]
                            val last = blocks.lastOrNull()
                            if (last is Bullets) blocks[blocks.lastIndex] = Bullets(last.items + entry) else blocks += Bullets(listOf(entry))
                        } else {
                            paragraph += line
                        }
                    }
                }
            }
            flush()
            // A fence still open is a reply mid-stream; show what has arrived.
            code?.let { blocks += Code(it.joinToString("\n")) }
            return blocks
        }
    }
}

private fun inline(text: String, code: SpanStyle): AnnotatedString = buildAnnotatedString { appendInline(text, code) }

/** `**bold**`, `*italic*`, `` `code` `` and `[text](url)`; a mark without its closing half stays as typed. */
private fun AnnotatedString.Builder.appendInline(text: String, code: SpanStyle) {
    var i = 0
    while (i < text.length) {
        if (text[i] == '`') {
            val end = text.indexOf('`', i + 1)
            if (end > i + 1) {
                withStyle(code) { append(text, i + 1, end) }
                i = end + 1
                continue
            }
        } else if (text.startsWith("**", i)) {
            val end = text.indexOf("**", i + 2)
            if (end > i + 2) {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { appendInline(text.substring(i + 2, end), code) }
                i = end + 2
                continue
            }
        } else if (text[i] == '*' && i + 1 < text.length && !text[i + 1].isWhitespace()) {
            val end = text.indexOf('*', i + 1)
            if (end > i + 1) {
                withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { appendInline(text.substring(i + 1, end), code) }
                i = end + 1
                continue
            }
        } else if (text[i] == '[') {
            val middle = text.indexOf("](", i + 1)
            val end = if (middle > i) text.indexOf(')', middle + 2) else -1
            if (end > middle + 2) {
                val link = LinkAnnotation.Url(
                    text.substring(middle + 2, end),
                    TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline)),
                )
                withLink(link) { appendInline(text.substring(i + 1, middle), code) }
                i = end + 1
                continue
            }
        }
        append(text[i])
        i++
    }
}
