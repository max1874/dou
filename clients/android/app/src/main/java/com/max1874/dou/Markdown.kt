package com.max1874.dou

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/** A reply's Markdown: paragraphs, headings, GFM tables, nested lists, blockquotes, fenced code and horizontal rules. */
@Composable
fun Markdown(text: String, modifier: Modifier = Modifier) {
    val blocks = remember(text) { Block.parse(text) }
    MarkdownBlocks(blocks, modifier)
}

@Composable
private fun MarkdownBlocks(blocks: List<Block>, modifier: Modifier = Modifier, compact: Boolean = false) {
    val colors = Dou.colors
    val body = MaterialTheme.typography.bodyLarge
    val codeSpan = SpanStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, background = colors.sel)
    Column(modifier.fillMaxWidth()) {
        blocks.forEachIndexed { index, block ->
            val top = if (index == 0) 0.dp else if (compact) 6.dp else when (block) {
                is Block.Heading -> if (block.level <= 2) 14.dp else 10.dp
                is Block.Table, is Block.Code, is Block.Rule -> 10.dp
                else -> 8.dp
            }
            Box(Modifier.padding(top = top)) {
                when (block) {
                    is Block.Paragraph -> Text(inline(block.text, codeSpan), style = body)
                    is Block.Heading -> {
                        val size = when (block.level) {
                            1 -> 18.sp
                            2 -> 16.sp
                            3 -> 15.sp
                            else -> 14.sp
                        }
                        Text(
                            inline(block.text, codeSpan),
                            style = body.copy(fontSize = size, lineHeight = size * 1.4f, fontWeight = FontWeight.SemiBold),
                        )
                    }
                    is Block.Bullets -> Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        for (item in block.items) {
                            Row(
                                Modifier.padding(start = (item.depth * 14).dp),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                val prefix = when (item.checked) {
                                    true -> "☑"
                                    false -> "☐"
                                    null -> item.marker
                                }
                                Text(prefix, style = body, color = if (item.checked == true) colors.text else colors.sub)
                                Text(inline(item.text, codeSpan), style = body)
                            }
                        }
                    }
                    is Block.Table -> TableBlock(block, codeSpan)
                    is Block.Quote -> {
                        val barColor = colors.line
                        Box(
                            Modifier.fillMaxWidth()
                                .drawBehind {
                                    drawRoundRect(
                                        color = barColor,
                                        topLeft = Offset.Zero,
                                        size = Size(3.dp.toPx(), size.height),
                                        cornerRadius = CornerRadius(1.5.dp.toPx()),
                                    )
                                }
                                .padding(start = 12.dp, top = 2.dp, bottom = 2.dp),
                        ) {
                            CompositionLocalProvider(LocalContentColor provides colors.sub) {
                                MarkdownBlocks(block.blocks, compact = true)
                            }
                        }
                    }
                    is Block.Code -> CodeBlock(block.language, block.text)
                    is Block.Rule -> HorizontalDivider(
                        modifier = Modifier.padding(vertical = 4.dp),
                        thickness = 1.dp,
                        color = colors.line,
                    )
                }
            }
        }
    }
}

@Composable
private fun TableBlock(table: Block.Table, codeSpan: SpanStyle) {
    val colors = Dou.colors
    val cols = table.headers.size
    if (cols == 0) return
    val rowCount = 1 + table.rows.size
    val maxCellWidthPx = with(LocalDensity.current) { 220.dp.roundToPx() }
    val shape = RoundedCornerShape(10.dp)
    val body = MaterialTheme.typography.bodyMedium

    Box(
        Modifier.horizontalScroll(rememberScrollState())
            .clip(shape)
            .background(colors.win, shape)
            .border(1.dp, colors.line, shape),
    ) {
        var headerHeight by remember(table) { mutableStateOf(0) }
        var rowTops by remember(table) { mutableStateOf(IntArray(0)) }

        Layout(
            modifier = Modifier.drawBehind {
                if (headerHeight > 0) {
                    drawRect(colors.sel.copy(alpha = 0.45f), Offset.Zero, Size(size.width, headerHeight.toFloat()))
                }
                val stroke = 1.dp.toPx()
                rowTops.forEachIndexed { idx, y ->
                    val lineColor = if (idx == 0) colors.line else colors.line.copy(alpha = 0.6f)
                    drawLine(lineColor, Offset(0f, y.toFloat()), Offset(size.width, y.toFloat()), strokeWidth = stroke)
                }
            },
            content = {
                table.headers.forEachIndexed { col, header ->
                    val align = table.alignments.getOrElse(col) { TableAlignment.LEADING }
                    Text(
                        inline(header, codeSpan),
                        style = body.copy(fontWeight = FontWeight.SemiBold),
                        textAlign = align.textAlign,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                    )
                }
                for (row in table.rows) {
                    row.forEachIndexed { col, value ->
                        val align = table.alignments.getOrElse(col) { TableAlignment.LEADING }
                        Text(
                            inline(value, codeSpan),
                            style = body,
                            textAlign = align.textAlign,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                        )
                    }
                }
            },
        ) { measurables, _ ->
            val cellConstraints = Constraints(minWidth = 0, maxWidth = maxCellWidthPx, minHeight = 0, maxHeight = Constraints.Infinity)
            val measured = measurables.map { it.measure(cellConstraints) }
            val colWidths = IntArray(cols)
            val rowHeights = IntArray(rowCount)
            for (r in 0 until rowCount) {
                for (c in 0 until cols) {
                    val p = measured[r * cols + c]
                    if (p.width > colWidths[c]) colWidths[c] = p.width
                    if (p.height > rowHeights[r]) rowHeights[r] = p.height
                }
            }
            val totalWidth = colWidths.sum()
            val totalHeight = rowHeights.sum()
            headerHeight = rowHeights[0]
            val tops = IntArray((rowCount - 1).coerceAtLeast(0))
            var accY = rowHeights[0]
            for (r in 1 until rowCount) {
                tops[r - 1] = accY
                accY += rowHeights[r]
            }
            rowTops = tops

            layout(totalWidth, totalHeight) {
                var y = 0
                for (r in 0 until rowCount) {
                    var x = 0
                    for (c in 0 until cols) {
                        val p = measured[r * cols + c]
                        val align = table.alignments.getOrElse(c) { TableAlignment.LEADING }
                        val dx = when (align) {
                            TableAlignment.LEADING -> 0
                            TableAlignment.CENTER -> (colWidths[c] - p.width) / 2
                            TableAlignment.TRAILING -> colWidths[c] - p.width
                        }
                        p.placeRelative(x + dx, y)
                        x += colWidths[c]
                    }
                    y += rowHeights[r]
                }
            }
        }
    }
}

@Composable
private fun CodeBlock(language: String?, code: String) {
    val colors = Dou.colors
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1500)
            copied = false
        }
    }
    val shape = RoundedCornerShape(10.dp)
    Column(
        Modifier.fillMaxWidth()
            .clip(shape)
            .background(colors.card, shape)
            .border(1.dp, colors.line, shape),
    ) {
        DisableSelection {
            Row(
                Modifier.fillMaxWidth()
                    .background(colors.sel.copy(alpha = 0.45f))
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (!language.isNullOrEmpty()) {
                    Text(
                        language,
                        style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
                        color = colors.sub,
                    )
                }
                Spacer(Modifier.weight(1f))
                Text(
                    if (copied) "已复制" else "复制",
                    style = MaterialTheme.typography.labelSmall,
                    color = if (copied) colors.ok else colors.sub,
                    modifier = Modifier.clickable {
                        val clipboard = context.getSystemService(ClipboardManager::class.java)
                        clipboard?.setPrimaryClip(ClipData.newPlainText("code", code))
                        copied = true
                    },
                )
            }
        }
        HorizontalDivider(thickness = 1.dp, color = colors.line)
        Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
            Text(
                code,
                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                softWrap = false,
                modifier = Modifier.padding(10.dp),
            )
        }
    }
}

private enum class TableAlignment(val textAlign: TextAlign) {
    LEADING(TextAlign.Start), CENTER(TextAlign.Center), TRAILING(TextAlign.End),
}

private data class ListItem(val marker: String, val text: String, val depth: Int, val checked: Boolean?)

private sealed interface Block {
    data class Paragraph(val text: String) : Block
    data class Heading(val level: Int, val text: String) : Block
    data class Bullets(val items: List<ListItem>) : Block
    data class Table(val headers: List<String>, val alignments: List<TableAlignment>, val rows: List<List<String>>) : Block
    data class Quote(val blocks: List<Block>) : Block
    data class Code(val language: String?, val text: String) : Block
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
            val listItems = mutableListOf<ListItem>()

            fun flushParagraph() {
                if (paragraph.isNotEmpty()) blocks += Paragraph(paragraph.joinToString("\n"))
                paragraph.clear()
            }
            fun flushList() {
                if (listItems.isNotEmpty()) blocks += Bullets(listItems.toList())
                listItems.clear()
            }
            fun flushAll() {
                flushParagraph()
                flushList()
            }

            var i = 0
            while (i < lines.size) {
                val line = lines[i]
                val trimmed = line.trim()

                val fence = openingFence(trimmed)
                if (fence != null) {
                    flushAll()
                    val codeLines = mutableListOf<String>()
                    i++
                    while (i < lines.size) {
                        val candidate = lines[i].trim()
                        if (candidate.length >= fence.length && candidate.all { it == fence.char }) {
                            i++
                            break
                        }
                        codeLines += lines[i]
                        i++
                    }
                    blocks += Code(fence.language, codeLines.joinToString("\n"))
                    continue
                }

                if (trimmed.isEmpty()) {
                    flushAll()
                    i++
                    continue
                }

                if (rule.matches(trimmed)) {
                    flushAll()
                    blocks += Rule
                    i++
                    continue
                }

                val title = heading.matchEntire(trimmed)
                if (title != null) {
                    flushAll()
                    blocks += Heading(title.groupValues[1].length, title.groupValues[2])
                    i++
                    continue
                }

                if (i + 1 < lines.size) {
                    val headers = splitTableCells(line)
                    val alignments = headers?.let { parseTableAlignments(lines[i + 1], it.size) }
                    if (headers != null && alignments != null) {
                        flushAll()
                        i += 2
                        val rows = mutableListOf<List<String>>()
                        while (i < lines.size) {
                            val rowLine = lines[i]
                            val rowTrimmed = rowLine.trim()
                            if (rowTrimmed.isEmpty() || openingFence(rowTrimmed) != null || rule.matches(rowTrimmed)
                                || heading.matches(rowTrimmed) || rowTrimmed.startsWith(">")
                            ) break
                            val cells = splitTableCells(rowLine) ?: break
                            val normalized = MutableList(headers.size) { idx -> cells.getOrElse(idx) { "" } }
                            rows += normalized
                            i++
                        }
                        blocks += Table(headers, alignments, rows)
                        continue
                    }
                }

                if (trimmed.startsWith(">")) {
                    flushAll()
                    val quoted = mutableListOf<String>()
                    while (i < lines.size) {
                        val t = lines[i].trim()
                        if (!t.startsWith(">")) break
                        val rest = t.drop(1).let { if (it.startsWith(" ")) it.drop(1) else it }
                        quoted += rest
                        i++
                    }
                    val inner = if (depth < 4) parse(quoted.joinToString("\n"), depth + 1) else listOf(Paragraph(quoted.joinToString("\n")))
                    if (inner.isNotEmpty()) blocks += Quote(inner)
                    continue
                }

                val item = parseListItem(line)
                if (item != null) {
                    flushParagraph()
                    listItems += item
                    i++
                    continue
                }

                flushList()
                paragraph += line
                i++
            }
            flushAll()
            return blocks
        }

        private data class Fence(val char: Char, val length: Int, val language: String?)

        private fun openingFence(trimmed: String): Fence? {
            val first = trimmed.firstOrNull() ?: return null
            if (first != '`' && first != '~') return null
            val count = trimmed.takeWhile { it == first }.length
            if (count < 3) return null
            val rest = trimmed.drop(count).trim()
            if (first == '`' && rest.contains('`')) return null
            val lang = rest.split(Regex("\\s+")).firstOrNull()?.takeIf { it.isNotEmpty() }
            return Fence(first, count, lang)
        }

        private fun parseListItem(line: String): ListItem? {
            val match = bullet.matchEntire(line) ?: return null
            val indent = match.groupValues[1].sumOf { if (it == '\t') 2 else 1 }
            val depth = (indent / 2).coerceAtMost(4)
            val rawMarker = match.groupValues[2]
            var content = match.groupValues[3]
            var checked: Boolean? = null
            when {
                content.startsWith("[ ] ") -> {
                    checked = false
                    content = content.drop(4)
                }
                content.startsWith("[x] ") || content.startsWith("[X] ") -> {
                    checked = true
                    content = content.drop(4)
                }
            }
            val marker = if (rawMarker.first().isDigit()) rawMarker else if (depth == 0) "•" else "◦"
            return ListItem(marker, content, depth, checked)
        }

        private fun splitTableCells(line: String): List<String>? {
            val trimmed = line.trim()
            if (trimmed.isEmpty()) return null
            val cells = mutableListOf<String>()
            val current = StringBuilder()
            var escaped = false
            var sawPipe = false
            for (ch in trimmed) {
                if (escaped) {
                    if (ch == '|') current.append('|') else current.append('\\').append(ch)
                    escaped = false
                } else if (ch == '\\') {
                    escaped = true
                } else if (ch == '|') {
                    sawPipe = true
                    cells += current.toString()
                    current.clear()
                } else {
                    current.append(ch)
                }
            }
            if (escaped) current.append('\\')
            cells += current.toString()
            if (!sawPipe) return null
            if (trimmed.startsWith("|")) cells.removeAt(0)
            if (trimmed.endsWith("|") && !trimmed.endsWith("\\|")) cells.removeAt(cells.lastIndex)
            val cleaned = cells.map { it.trim() }
            return cleaned.takeIf { it.isNotEmpty() }
        }

        private fun parseTableAlignments(line: String, columnCount: Int): List<TableAlignment>? {
            if (columnCount <= 0) return null
            val cells = splitTableCells(line) ?: return null
            if (cells.size != columnCount) return null
            return cells.map { cell ->
                if (!separatorCell.matches(cell)) return null
                val left = cell.startsWith(":")
                val right = cell.endsWith(":")
                when {
                    left && right -> TableAlignment.CENTER
                    right -> TableAlignment.TRAILING
                    else -> TableAlignment.LEADING
                }
            }
        }
    }
}

private fun inline(text: String, code: SpanStyle): AnnotatedString = buildAnnotatedString { appendInline(text, code) }

/** Strips inline Markdown syntax for single-line previews (e.g. quoted replies). */
fun stripInlineMarkdown(text: String): String =
    inline(text, SpanStyle()).text.replace(Regex("\\s+"), " ").trim()

/** `**bold**`, `__bold__`, `*italic*`, `~~del~~`, `` `code` `` and `[text](url)`; unclosed marks stay as typed. */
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
        } else if (text.startsWith("__", i)) {
            val end = text.indexOf("__", i + 2)
            if (end > i + 2) {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { appendInline(text.substring(i + 2, end), code) }
                i = end + 2
                continue
            }
        } else if (text.startsWith("~~", i)) {
            val end = text.indexOf("~~", i + 2)
            if (end > i + 2) {
                withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { appendInline(text.substring(i + 2, end), code) }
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
