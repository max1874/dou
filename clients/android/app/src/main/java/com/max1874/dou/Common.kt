package com.max1874.dou

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Dou's logo in a white circle, as the title bar and the thinking line show it; a green dot when Dou is online. */
@Composable
fun Logo(size: Dp, online: Boolean = false) {
    Box(Modifier.size(size)) {
        Box(Modifier.fillMaxSize().clip(CircleShape).background(Color.White).border(1.dp, Dou.colors.line, CircleShape)) {
            // The mockup crops the line art a little (background-size 112%), so the face fills the circle.
            Image(painterResource(R.drawable.logo), contentDescription = null, modifier = Modifier.fillMaxSize().scale(1.12f))
        }
        val dot by animateFloatAsState(if (online) 1f else 0f, Motion.SWAP.spec(), label = "online")
        Box(
            Modifier.align(Alignment.BottomEnd).offset(1.dp, 1.dp).size(size * 0.28f).graphicsLayer { alpha = dot }
                .background(Dou.colors.win, CircleShape).padding(2.dp).background(Dou.colors.ok, CircleShape),
        )
    }
}

/**
 * The mockup's small rounded button (查看, 撤销, 删除, 试跑, 转到后台, 停止). It keeps the mockup's height rather than
 * Material's 48 dp touch target, which would space the cards and capsules apart.
 */
@Composable
fun Pill(text: String, primary: Boolean = false, icon: Int? = null, enabled: Boolean = true, action: () -> Unit) {
    val colors = Dou.colors
    val content = if (primary) colors.onAccent else colors.text
    val opacity by animateFloatAsState(if (enabled) 1f else 0.45f, Motion.PRESS.spec(), label = "enabled")
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        Surface(
            onClick = action,
            modifier = Modifier.graphicsLayer { alpha = opacity },
            enabled = enabled,
            shape = CircleShape,
            color = if (primary) colors.accent else colors.win,
            contentColor = content,
            border = if (primary) null else BorderStroke(1.dp, colors.line),
        ) {
            Row(
                Modifier.padding(horizontal = 13.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (icon != null) Icon(painterResource(icon), contentDescription = null, modifier = Modifier.size(10.dp))
                Swap(text) { Text(it, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium) }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackTopBar(title: String, back: () -> Unit) {
    TopAppBar(
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = {
            IconButton(onClick = back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回") }
        },
    )
}

/** What a screen shows in place of content it does not have: loading while [title] is null, otherwise why not. */
@Composable
fun Placeholder(title: String?, message: String? = null) {
    Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
        if (title == null) {
            CircularProgressIndicator()
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                if (message != null) {
                    Text(
                        message,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

/**
 * [content], with a [Placeholder] over it while [missing] holds the placeholder's title and message. The two crossfade as
 * a presence does, and [content] stays composed under the placeholder, so a list scrolled while it loads keeps its place.
 */
@Composable
fun PlaceholderOver(missing: Pair<String?, String?>?, content: @Composable () -> Unit) {
    val shown by animateFloatAsState(if (missing == null) 1f else 0f, Motion.PRESENCE.spec(), label = "content")
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.graphicsLayer { alpha = shown }) { content() }
        Crossfade(missing, animationSpec = Motion.PRESENCE.spec(), label = "placeholder") { it?.let { (title, message) -> Placeholder(title, message) } }
    }
}

/**
 * The highlighter (`DESIGN.md`, "划线"): a soft band behind each line of the text, the way a marker goes over a line in a
 * note. It marks the line of Max's notes an answer drew on, in the conversation and in the note itself, and nothing else.
 */
@Composable
fun MarkedText(text: String, style: TextStyle, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE) {
    var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
    val mark = Dou.colors.hl
    Text(
        text,
        style = style,
        color = Dou.colors.text,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { layout = it },
        modifier = modifier.drawBehind {
            val lines = layout ?: return@drawBehind
            val (beside, radius) = 5.dp.toPx() to 4.dp.toPx()
            for (line in 0 until lines.lineCount) {
                val (top, bottom) = lines.getLineTop(line) + 1.dp.toPx() to lines.getLineBottom(line) - 1.dp.toPx()
                val (left, right) = lines.getLineLeft(line) - beside to lines.getLineRight(line) + beside
                drawRoundRect(mark, Offset(left, top), Size(right - left, bottom - top), CornerRadius(radius))
            }
        },
    )
}

@Composable
fun SectionHeader(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 4.dp),
    )
}

/** A label and its value on one row. */
@Composable
fun Fact(label: String, value: String) {
    ListItem(
        headlineContent = { Text(label) },
        trailingContent = { Text(value, style = MaterialTheme.typography.bodyLarge) },
    )
}

@Composable
fun Footnote(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
    )
}
