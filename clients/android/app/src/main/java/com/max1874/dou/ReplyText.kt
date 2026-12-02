package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ProvideTextStyle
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import kotlinx.coroutines.delay

/**
 * What Dou wrote, set as text to read: Markdown as paragraphs, headings, lists, tables and code, or exactly as a tool
 * supplied it (a mail draft keeps its addresses, links and blank lines).
 */
@Composable
fun ReplyText(text: String, verbatim: Boolean = false) {
    ProvideTextStyle(MaterialTheme.typography.bodyLarge) {
        if (verbatim) Text(text, Modifier.fillMaxWidth()) else Blocks(remember(text) { Block.parse(text) })
    }
}

@Composable
private fun codeSpan() = SpanStyle(fontFamily = FontFamily.Monospace, fontSize = 0.9.em, background = Tokens.code.color)

@Composable
private fun Blocks(blocks: List<Block>, quoted: Boolean = false) {
    val code = codeSpan()
    Column(Modifier.fillMaxWidth()) {
        blocks.forEachIndexed { index, block ->
            // A heading stays close to what it heads, and further from what came before it.
            val previous = blocks.getOrNull(index - 1)
            val gap = when {
                previous == null -> 0.dp
                quoted || previous is Block.Heading -> 8.dp
                block is Block.Heading -> 22.dp
                else -> 14.dp
            }
            Box(Modifier.padding(top = gap)) {
                when (block) {
                    is Block.Paragraph -> Text(inline(block.text, code))
                    is Block.Heading -> Text(
                        inline(block.text, code),
                        style = if (block.level == 1) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    is Block.Bullets -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (item in block.items) {
                            Row(Modifier.padding(start = (item.depth * 20).dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                val marker = when {
                                    item.checked != null -> if (item.checked) "☑" else "☐"
                                    item.marker.isNotEmpty() -> item.marker
                                    else -> if (item.depth == 0) "•" else "◦"
                                }
                                Text(marker, Modifier.widthIn(min = 14.dp), color = if (item.checked == true) LocalContentColor.current else secondary, textAlign = TextAlign.End)
                                Text(inline(item.text, code), Modifier.weight(1f))
                            }
                        }
                    }
                    is Block.Table -> TableBlock(block)
                    is Block.Quote -> Row(Modifier.height(IntrinsicSize.Min)) {
                        Box(Modifier.width(3.dp).padding(vertical = 2.dp).fillMaxHeight().background(MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(2.dp)))
                        Box(Modifier.padding(start = 11.dp)) {
                            CompositionLocalProvider(LocalContentColor provides secondary) { Blocks(block.blocks, quoted = true) }
                        }
                    }
                    is Block.Code -> CodeBlock(block.text)
                    Block.Rule -> HorizontalDivider(Modifier.padding(vertical = 4.dp), color = MaterialTheme.colorScheme.outlineVariant)
                }
            }
        }
    }
}

/**
 * A table without boxes: a rule under the header and between rows. Up to four columns share the width; a wider table keeps
 * each column as wide as its widest cell, up to 260 dp, and scrolls sideways.
 */
@Composable
private fun TableBlock(table: Block.Table) {
    val columns = table.headers.size
    val fills = columns <= 4
    val code = codeSpan()
    val rule = MaterialTheme.colorScheme.outlineVariant
    var tops by remember(table) { mutableStateOf(IntArray(0)) }
    Box(if (fills) Modifier.fillMaxWidth() else Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
        Layout(
            content = {
                for ((row, cells) in (listOf(table.headers) + table.rows).withIndex()) {
                    cells.forEachIndexed { column, cell ->
                        Text(
                            inline(cell, code),
                            Modifier.padding(start = if (column == 0) 0.dp else 10.dp, end = if (column == columns - 1) 0.dp else 10.dp, top = 9.dp, bottom = 9.dp),
                            style = if (row == 0) MaterialTheme.typography.bodySmall else MaterialTheme.typography.bodyMedium,
                            fontWeight = if (row == 0) FontWeight.Medium else null,
                            color = if (row == 0) secondary else LocalContentColor.current,
                            textAlign = when (table.alignments.getOrNull(column)) {
                                TableAlignment.CENTER -> TextAlign.Center
                                TableAlignment.TRAILING -> TextAlign.End
                                else -> TextAlign.Start
                            },
                        )
                    }
                }
            },
            modifier = Modifier.drawBehind {
                for (y in tops) drawLine(rule, Offset(0f, y.toFloat()), Offset(size.width, y.toFloat()), 1.dp.toPx())
            },
        ) { measurables, constraints ->
            val widths = if (fills) {
                IntArray(columns) { constraints.maxWidth / columns }
            } else {
                IntArray(columns) { column ->
                    measurables.filterIndexed { index, _ -> index % columns == column }.maxOf { it.maxIntrinsicWidth(Constraints.Infinity) }
                        .coerceAtMost(260.dp.roundToPx())
                }
            }
            val placeables = measurables.mapIndexed { index, cell -> cell.measure(Constraints.fixedWidth(widths[index % columns])) }
            val heights = placeables.chunked(columns).map { row -> row.maxOf { it.height } }
            tops = heights.runningFold(0) { y, height -> y + height }.drop(1).dropLast(1).toIntArray()
            layout(widths.sum(), heights.sum()) {
                var y = 0
                placeables.chunked(columns).forEachIndexed { row, cells ->
                    var x = 0
                    cells.forEachIndexed { column, cell ->
                        cell.placeRelative(x, y)
                        x += widths[column]
                    }
                    y += heights[row]
                }
            }
        }
    }
}

@Composable
private fun CodeBlock(code: String) {
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1500)
            copied = false
        }
    }
    Box(Modifier.fillMaxWidth().background(Tokens.code.color, RoundedCornerShape(10.dp))) {
        Box(Modifier.horizontalScroll(rememberScrollState())) {
            Text(code, Modifier.padding(14.dp), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace), softWrap = false)
        }
        IconButton(onClick = { context.copy(code).also { copied = true } }, Modifier.align(Alignment.TopEnd)) {
            if (copied) Icon(Icons.Outlined.Check, "已复制", Modifier.size(18.dp), tint = secondary)
            else Icon(painterResource(R.drawable.ic_copy), "复制代码", Modifier.size(18.dp), tint = secondary)
        }
    }
}
