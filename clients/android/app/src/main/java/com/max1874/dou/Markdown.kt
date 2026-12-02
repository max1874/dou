package com.max1874.dou

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle

enum class TableAlignment { LEADING, CENTER, TRAILING }

data class ListItem(val marker: String, val text: String, val depth: Int, val checked: Boolean?)

/** Markdown as blocks to set: what Dou writes, read rather than typed. */
sealed interface Block {
    data class Paragraph(val text: String) : Block
    data class Heading(val level: Int, val text: String) : Block
    data class Bullets(val items: List<ListItem>) : Block
    data class Table(val headers: List<String>, val alignments: List<TableAlignment>, val rows: List<List<String>>) : Block
    data class Quote(val blocks: List<Block>) : Block
    data class Code(val text: String) : Block
    data object Rule : Block

    companion object {
        private val heading = Regex("(#{1,6})[ \\t]+(.+?)(?:[ \\t]+#+)?")
        private val rule = Regex("([-*_])(?:[ \\t]*\\1){2,}")
        private val bullet = Regex("([ \\t]*)([-*+]|\\d+[.)])[ \\t]+(.+)")
        private val separatorCell = Regex(":?-+:?")

        fun parse(text: String, depth: Int = 0): List<Block> {
            val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
            val blocks = mutableListOf<Block>()
            val paragraph = mutableListOf<String>()
            val items = mutableListOf<ListItem>()
            fun flush() {
                if (paragraph.isNotEmpty()) blocks += Paragraph(paragraph.joinToString("\n"))
                if (items.isNotEmpty()) blocks += Bullets(items.toList())
                paragraph.clear()
                items.clear()
            }

            var i = 0
            while (i < lines.size) {
                val line = lines[i]
                val trimmed = line.trim()
                val fence = fence(trimmed)
                val headers = if (i + 1 < lines.size) cells(line) else null
                val alignments = headers?.let { alignments(lines[i + 1], it.size) }
                val item = listItem(line)
                when {
                    fence != null -> {
                        flush()
                        val code = mutableListOf<String>()
                        i++
                        while (i < lines.size) {
                            val candidate = lines[i].trim()
                            i++
                            if (candidate.length >= fence.second && candidate.all { it == fence.first }) break
                            code += lines[i - 1]
                        }
                        blocks += Code(code.joinToString("\n"))
                        continue
                    }
                    trimmed.isEmpty() -> flush()
                    rule.matches(trimmed) -> {
                        flush()
                        blocks += Rule
                    }
                    heading.matches(trimmed) -> {
                        flush()
                        val match = heading.matchEntire(trimmed)!!
                        blocks += Heading(match.groupValues[1].length, match.groupValues[2])
                    }
                    headers != null && alignments != null -> {
                        flush()
                        i += 2
                        val rows = mutableListOf<List<String>>()
                        while (i < lines.size) {
                            val row = lines[i].trim()
                            if (row.isEmpty() || fence(row) != null || rule.matches(row) || heading.matches(row) || row.startsWith(">")) break
                            val values = cells(lines[i]) ?: break
                            rows += List(headers.size) { values.getOrElse(it) { "" } }
                            i++
                        }
                        blocks += Table(headers, alignments, rows)
                        continue
                    }
                    trimmed.startsWith(">") -> {
                        flush()
                        val quoted = mutableListOf<String>()
                        while (i < lines.size && lines[i].trim().startsWith(">")) {
                            quoted += lines[i].trim().drop(1).removePrefix(" ")
                            i++
                        }
                        val inner = quoted.joinToString("\n")
                        blocks += Quote(if (depth < 4) parse(inner, depth + 1) else listOf(Paragraph(inner)))
                        continue
                    }
                    item != null -> {
                        if (paragraph.isNotEmpty()) {
                            blocks += Paragraph(paragraph.joinToString("\n"))
                            paragraph.clear()
                        }
                        items += item
                    }
                    else -> {
                        if (items.isNotEmpty()) {
                            blocks += Bullets(items.toList())
                            items.clear()
                        }
                        paragraph += line
                    }
                }
                i++
            }
            flush()
            return blocks
        }

        /** An opening code fence: its character and length. */
        private fun fence(trimmed: String): Pair<Char, Int>? {
            val first = trimmed.firstOrNull()?.takeIf { it == '`' || it == '~' } ?: return null
            val count = trimmed.takeWhile { it == first }.length
            if (count < 3 || (first == '`' && '`' in trimmed.drop(count))) return null
            return first to count
        }

        private fun listItem(line: String): ListItem? {
            val match = bullet.matchEntire(line) ?: return null
            val depth = (match.groupValues[1].sumOf { if (it == '\t') 2 else 1 } / 2).coerceAtMost(4)
            val marker = match.groupValues[2]
            val content = match.groupValues[3]
            val checked = when {
                content.startsWith("[ ] ") -> false
                content.startsWith("[x] ") || content.startsWith("[X] ") -> true
                else -> null
            }
            return ListItem(if (marker.first().isDigit()) marker else "", if (checked == null) content else content.drop(4), depth, checked)
        }

        /** A table row's cells, `\|` kept as a pipe; null for a line with no pipe. */
        private fun cells(line: String): List<String>? {
            val trimmed = line.trim()
            if ('|' !in trimmed) return null
            val cells = mutableListOf(StringBuilder())
            var escaped = false
            for (ch in trimmed) {
                when {
                    escaped -> cells.last().append(if (ch == '|') "|" else "\\$ch").also { escaped = false }
                    ch == '\\' -> escaped = true
                    ch == '|' -> cells += StringBuilder()
                    else -> cells.last().append(ch)
                }
            }
            if (trimmed.startsWith("|")) cells.removeAt(0)
            if (trimmed.endsWith("|") && !trimmed.endsWith("\\|")) cells.removeAt(cells.lastIndex)
            return cells.map { it.toString().trim() }.takeIf { it.isNotEmpty() }
        }

        private fun alignments(line: String, count: Int): List<TableAlignment>? {
            val cells = cells(line)?.takeIf { it.size == count } ?: return null
            return cells.map { cell ->
                if (!separatorCell.matches(cell)) return null
                when {
                    cell.startsWith(":") && cell.endsWith(":") -> TableAlignment.CENTER
                    cell.endsWith(":") -> TableAlignment.TRAILING
                    else -> TableAlignment.LEADING
                }
            }
        }
    }
}

/** `**bold**`, `__bold__`, `*italic*`, `~~del~~`, `` `code` `` and `[text](url)`; unclosed marks stay as typed. */
fun inline(text: String, code: SpanStyle = SpanStyle()): AnnotatedString = buildAnnotatedString { appendInline(text, code) }

private val pairs = listOf(
    "**" to SpanStyle(fontWeight = FontWeight.Bold),
    "__" to SpanStyle(fontWeight = FontWeight.Bold),
    "~~" to SpanStyle(textDecoration = TextDecoration.LineThrough),
)

private fun AnnotatedString.Builder.appendInline(text: String, code: SpanStyle) {
    var i = 0
    while (i < text.length) {
        val pair = pairs.firstOrNull { text.startsWith(it.first, i) }
        if (pair != null) {
            val end = text.indexOf(pair.first, i + 2)
            if (end > i + 2) {
                withStyle(pair.second) { appendInline(text.substring(i + 2, end), code) }
                i = end + 2
                continue
            }
        } else if (text[i] == '`') {
            val end = text.indexOf('`', i + 1)
            if (end > i + 1) {
                withStyle(code) { append(text, i + 1, end) }
                i = end + 1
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
                val link = LinkAnnotation.Url(text.substring(middle + 2, end), TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline)))
                withLink(link) { appendInline(text.substring(i + 1, middle), code) }
                i = end + 1
                continue
            }
        }
        append(text[i])
        i++
    }
}

/** Inline Markdown's marks left out, on one line: for previews such as a quoted reply. */
fun stripInlineMarkdown(text: String): String = inline(text).text.replace(Regex("\\s+"), " ").trim()

/** A note line as prose: table cells joined with " · ", list and heading marks and inline Markdown dropped. */
fun plainLine(line: String): String {
    val trimmed = line.trim()
    val text = if (trimmed.startsWith("|")) trimmed.split('|').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
    else trimmed.replace(Regex("^(#+|[-*+]|\\d+[.)])\\s+"), "")
    return stripInlineMarkdown(text)
}

/**
 * One line of a note as it reads in the note, not as it is typed: Markdown's marks left out and a table row as its cells,
 * indentation and list marks kept. The second value says whether the line is a heading.
 */
fun noteLine(line: String): Pair<String, Boolean> {
    val trimmed = line.trim()
    return when {
        trimmed.isEmpty() -> " " to false
        trimmed.startsWith("#") -> plainLine(trimmed) to true
        // The row of dashes under a table's header says nothing.
        trimmed.startsWith("|") -> plainLine(trimmed).let { if (it.all { c -> c in "-: ·" }) " " else it } to false
        else -> line.takeWhile { it.isWhitespace() } + stripInlineMarkdown(trimmed) to false
    }
}
