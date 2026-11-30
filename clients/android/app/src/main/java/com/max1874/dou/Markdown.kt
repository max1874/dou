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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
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

/** The Core marks text that must be read exactly as presented, such as an outgoing plain-text email. */
@Composable
fun ReplyText(text: String, verbatim: Boolean) {
    if (verbatim) {
        Text(text, style = MaterialTheme.typography.bodyLarge)
    } else {
        val blocks = remember(text) { Block.parse(text) }
        MarkdownBlocks(blocks)
    }
}

@Composable
private fun MarkdownBlocks(blocks: List<Block>, modifier: Modifier = Modifier, compact: Boolean = false) {
    val colors = Dou.colors
    val body = MaterialTheme.typography.bodyLarge
    val codeSpan = SpanStyle(fontFamily = FontFamily.Monospace, fontSize = 13.5.sp, background = colors.sel)
    // As wide as the widest block, so a short reply's bubble is as wide as its words.
    Column(modifier) {
        blocks.forEachIndexed { index, block ->
            val previous = if (index > 0) blocks[index - 1] else null
            val top = when {
                index == 0 -> 0.dp
                compact -> 10.dp
                previous is Block.Heading -> 6.dp
                block is Block.Heading -> if (block.level <= 2) 26.dp else 18.dp
                block is Block.Table || block is Block.Code || block is Block.Rule -> 18.dp
                else -> 20.dp
            }
            Box(Modifier.padding(top = top)) {
                when (block) {
                    is Block.Paragraph -> Text(inline(block.text, codeSpan), style = body)
                    is Block.Heading -> {
                        val size = when (block.level) {
                            1 -> 21.sp
                            2 -> 18.sp
                            3 -> 16.sp
                            else -> 15.sp
                        }
                        Text(
                            inline(block.text, codeSpan),
                            style = body.copy(fontSize = size, lineHeight = size * 1.35f, fontWeight = FontWeight.SemiBold),
                        )
                    }
                    is Block.Bullets -> Column(verticalArrangement = Arrangement.spacedBy(if (compact) 10.dp else 18.dp)) {
                        for (item in block.items) {
                            val isBullet = item.checked == null && (item.marker == "•" || item.marker == "◦")
                            if (isBullet) {
                                Row(
                                    Modifier.padding(start = (10 + item.depth * 18).dp),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    verticalAlignment = Alignment.Top,
                                ) {
                                    val dotModifier = Modifier
                                        .padding(top = 9.5.dp)
                                        .size(3.5.dp)
                                        .let {
                                            if (item.depth == 0) it.background(colors.text, CircleShape)
                                            else it.border(1.dp, colors.sub, CircleShape)
                                        }
                                    Box(dotModifier)
                                    Text(inline(item.text, codeSpan), style = body, modifier = Modifier.weight(1f))
                                }
                            } else {
                                Row(
                                    Modifier.padding(start = (8 + item.depth * 18).dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    verticalAlignment = Alignment.Top,
                                ) {
                                    val prefix = when (item.checked) {
                                        true -> "☑"
                                        false -> "☐"
                                        null -> item.marker
                                    }
                                    Text(prefix, style = body, color = if (item.checked == true) colors.text else colors.sub)
                                    Text(inline(item.text, codeSpan), style = body, modifier = Modifier.weight(1f))
                                }
                            }
                        }
                    }
                    is Block.Table -> TableBlock(block, codeSpan)
                    is Block.Quote -> {
                        val barColor = colors.faint.copy(alpha = 0.45f)
                        Box(
                            Modifier.fillMaxWidth()
                                .drawBehind {
                                    drawRoundRect(
                                        color = barColor,
                                        topLeft = Offset.Zero,
                                        size = Size(2.5.dp.toPx(), size.height),
                                        cornerRadius = CornerRadius(1.25.dp.toPx()),
                                    )
                                }
                                .padding(start = 14.dp, top = 2.dp, bottom = 2.dp),
                        ) {
                            CompositionLocalProvider(LocalContentColor provides colors.sub) {
                                MarkdownBlocks(block.blocks, compact = true)
                            }
                        }
                    }
                    is Block.Code -> CodeBlock(block.language, block.text)
                    is Block.Rule -> HorizontalDivider(
                        modifier = Modifier.padding(vertical = 4.dp),
                        thickness = 0.5.dp,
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
    val density = LocalDensity.current
    val maxCellWidthPx = with(density) { 210.dp.roundToPx() }
    val minColWidthPx = with(density) { 56.dp.roundToPx() }
    val body = MaterialTheme.typography.bodyMedium
    val fullWidth = cols <= 3

    val content: @Composable () -> Unit = {
        var rowTops by remember(table) { mutableStateOf(IntArray(0)) }

        Layout(
            modifier = (if (fullWidth) Modifier.fillMaxWidth() else Modifier)
                .drawBehind {
                    val headerStroke = 1.dp.toPx()
                    val rowStroke = 0.5.dp.toPx()
                    rowTops.forEachIndexed { idx, y ->
                        val lineColor = if (idx == 0) colors.line else colors.line.copy(alpha = 0.65f)
                        val stroke = if (idx == 0) headerStroke else rowStroke
                        drawLine(lineColor, Offset(0f, y.toFloat()), Offset(size.width, y.toFloat()), strokeWidth = stroke)
                    }
                },
            content = {
                table.headers.forEachIndexed { col, header ->
                    val align = table.alignments.getOrElse(col) { TableAlignment.LEADING }
                    Text(
                        inline(header, codeSpan),
                        style = body.copy(fontSize = 14.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.text,
                        textAlign = align.textAlign,
                        modifier = Modifier.padding(
                            start = if (col == 0) 0.dp else 12.dp,
                            end = if (col == cols - 1) 0.dp else 12.dp,
                            top = 6.dp,
                            bottom = 10.dp,
                        ),
                    )
                }
                for (row in table.rows) {
                    row.forEachIndexed { col, value ->
                        val align = table.alignments.getOrElse(col) { TableAlignment.LEADING }
                        Text(
                            inline(value, codeSpan),
                            style = body.copy(fontSize = 14.5.sp, lineHeight = 21.sp),
                            color = colors.text,
                            textAlign = align.textAlign,
                            modifier = Modifier.padding(
                                start = if (col == 0) 0.dp else 12.dp,
                                end = if (col == cols - 1) 0.dp else 12.dp,
                                top = 11.dp,
                                bottom = 11.dp,
                            ),
                        )
                    }
                }
            },
        ) { measurables, constraints ->
            val naturalLimit = if (fullWidth && constraints.hasBoundedWidth) constraints.maxWidth else maxCellWidthPx
            val probeConstraints = Constraints(minWidth = 0, maxWidth = naturalLimit, minHeight = 0, maxHeight = Constraints.Infinity)
            var measured = measurables.map { it.measure(probeConstraints) }
            val colWidths = IntArray(cols)
            for (r in 0 until rowCount) {
                for (c in 0 until cols) {
                    val w = measured[r * cols + c].width
                    if (w > colWidths[c]) colWidths[c] = w
                }
            }
            if (fullWidth && constraints.hasBoundedWidth) {
                val available = constraints.maxWidth
                val naturalSum = colWidths.sum()
                if (naturalSum < available) {
                    // Match editorial tables: give remaining width to column 0 while keeping trailing columns crisp.
                    colWidths[0] += available - naturalSum
                } else if (naturalSum > available && available > 0) {
                    val scale = available.toFloat() / naturalSum.toFloat()
                    var used = 0
                    for (c in 0 until cols) {
                        val allocated = if (c == cols - 1) {
                            (available - used).coerceAtLeast(minColWidthPx.coerceAtMost(available))
                        } else {
                            (colWidths[c] * scale).toInt().coerceAtLeast(minColWidthPx.coerceAtMost(available / cols))
                        }
                        colWidths[c] = allocated
                        used += allocated
                    }
                    measured = measurables.mapIndexed { idx, measurable ->
                        val c = idx % cols
                        measurable.measure(Constraints(minWidth = 0, maxWidth = colWidths[c], minHeight = 0, maxHeight = Constraints.Infinity))
                    }
                }
            }
            val rowHeights = IntArray(rowCount)
            for (r in 0 until rowCount) {
                for (c in 0 until cols) {
                    val h = measured[r * cols + c].height
                    if (h > rowHeights[r]) rowHeights[r] = h
                }
            }
            val totalWidth = colWidths.sum()
            val totalHeight = rowHeights.sum()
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

    if (fullWidth) {
        content()
    } else {
        Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) { content() }
    }
}

@Composable
private fun CodeBlock(language: String?, code: String) {
    val colors = Dou.colors
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1500)
            copied = false
        }
    }
    val shape = RoundedCornerShape(12.dp)
    Column(
        Modifier.fillMaxWidth()
            .clip(shape)
            .background(colors.card, shape)
            .border(0.5.dp, colors.line, shape),
    ) {
        DisableSelection {
            Row(
                Modifier.fillMaxWidth()
                    .background(colors.sel.copy(alpha = 0.35f))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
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
                Box(
                    Modifier.clickable {
                        val clipboard = context.getSystemService(ClipboardManager::class.java)
                        clipboard?.setPrimaryClip(ClipData.newPlainText("code", code))
                        haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                        copied = true
                    },
                    contentAlignment = Alignment.CenterEnd,
                ) {
                    // The longer word, unseen, holds the width, so the swap never moves the header.
                    Text("已复制", style = MaterialTheme.typography.labelSmall, modifier = Modifier.alpha(0f).clearAndSetSemantics {})
                    Swap(copied, contentAlignment = Alignment.CenterEnd) { done ->
                        Text(if (done) "已复制" else "复制", style = MaterialTheme.typography.labelSmall, color = if (done) colors.ok else colors.sub)
                    }
                }
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
            Text(
                code,
                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 19.sp),
                softWrap = false,
                modifier = Modifier.padding(12.dp),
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
