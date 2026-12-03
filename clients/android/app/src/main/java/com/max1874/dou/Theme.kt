package com.max1874.dou

import android.animation.ValueAnimator
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

// The look in one place. Material's roles carry text and backgrounds, neutral and without an accent: what can be pressed
// is ink. `Tokens` holds only what is Dou's own.

private val LocalDark = staticCompositionLocalOf { false }

/** A token in the current theme. */
val Tokens.Pair.color: Color @Composable get() = if (LocalDark.current) dark else light

private val light = lightColorScheme(
    primary = Color.Black, onPrimary = Color.White,
    secondaryContainer = Tokens.raised.light, onSecondaryContainer = Color.Black,
    background = Color.White, onBackground = Color.Black, surface = Color.White, onSurface = Color.Black,
    surfaceVariant = Tokens.raised.light, onSurfaceVariant = Color(0xFF6E6E73),
    outline = Color(0xFFC6C6C8), outlineVariant = Color(0xFFE5E5EA),
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF7F7F8), surfaceContainer = Color(0xFFF2F2F4),
    surfaceContainerHigh = Color(0xFFECECEF), surfaceContainerHighest = Color(0xFFE5E5EA),
    error = Tokens.danger.light, surfaceTint = Color.Transparent,
)

private val dark = darkColorScheme(
    primary = Color.White, onPrimary = Color.Black,
    secondaryContainer = Tokens.raised.dark, onSecondaryContainer = Color.White,
    background = Color(0xFF0E0E0F), onBackground = Color.White, surface = Color(0xFF0E0E0F), onSurface = Color.White,
    surfaceVariant = Tokens.raised.dark, onSurfaceVariant = Color(0xFF98989D),
    outline = Color(0xFF545458), outlineVariant = Color(0xFF2C2C2E),
    surfaceContainerLowest = Color(0xFF0E0E0F), surfaceContainerLow = Color(0xFF161618), surfaceContainer = Color(0xFF1C1C1E),
    surfaceContainerHigh = Color(0xFF242426), surfaceContainerHighest = Color(0xFF2C2C2E),
    error = Tokens.danger.dark, surfaceTint = Color.Transparent,
)

@Composable
fun DouTheme(dark: Boolean, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalDark provides dark) {
        MaterialTheme(colorScheme = if (dark) com.max1874.dou.dark else light, content = content)
    }
}

val secondary: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant

/**
 * Dou's motion, named for what changes, each on its token's duration. Nothing bounces, and Compose scales every animation
 * by the system's animator duration, so "remove animations" needs nothing here.
 */
enum class Motion(private val duration: Int) {
    /** Press and enabled. */
    PRESS(Tokens.Duration.press),

    /** An icon, word or number replaced in place. */
    SWAP(Tokens.Duration.swap),

    /** A line, an error or a loaded picture arriving or leaving. */
    PRESENCE(Tokens.Duration.presence),

    /** A fold opening and pushing what is below. */
    EXPAND(Tokens.Duration.expand),

    /** A screen pushed from the edge. */
    PANEL(Tokens.Duration.panel);

    fun <T> spec(): FiniteAnimationSpec<T> = tween(duration, easing = if (this == PRESS) EaseOut else FastOutSlowInEasing)
}

/** The one loop: a dot breathing while Dou works. With animations off it would stand at one end, so it stands at 0.75. */
@Composable
fun Modifier.breathing(): Modifier {
    if (!ValueAnimator.areAnimatorsEnabled()) return alpha(0.75f)
    val level = rememberInfiniteTransition(label = "breathing")
        .animateFloat(0.3f, 0.9f, infiniteRepeatable(tween(800, easing = EaseInOut), RepeatMode.Reverse), label = "alpha")
    return graphicsLayer { alpha = level.value }
}

/** Dou's face: the line-art portrait on white in a circle, with a dot where his state shows. */
@Composable
fun Face(size: Dp, online: Boolean? = null) {
    Box(Modifier.size(size)) {
        Image(
            painterResource(R.drawable.logo), null,
            Modifier.fillMaxSize().clip(CircleShape).background(Color.White)
                .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape).scale(1.12f),
            contentScale = ContentScale.Crop,
        )
        if (online != null) {
            Box(
                Modifier.align(Alignment.BottomEnd).offset(1.dp, 1.dp).size(maxOf(size * 0.3f, 11.dp))
                    .background(MaterialTheme.colorScheme.background, CircleShape).padding(2.dp)
                    .background(if (online) Tokens.ok.color else MaterialTheme.colorScheme.outline, CircleShape),
            )
        }
    }
}

/** The highlighter: a soft band behind each line of a quoted note line. The one colour in the conversation. */
@Composable
fun MarkedText(text: String, style: TextStyle, modifier: Modifier = Modifier, maxLines: Int = Int.MAX_VALUE) {
    var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
    val mark = Tokens.marked.color
    Text(
        text, style = style, maxLines = maxLines, overflow = TextOverflow.Ellipsis, onTextLayout = { layout = it },
        modifier = modifier.drawBehind {
            val lines = layout ?: return@drawBehind
            for (line in 0 until lines.lineCount) {
                val topLeft = Offset(lines.getLineLeft(line) - 3.dp.toPx(), lines.getLineTop(line) + 1.dp.toPx())
                val size = Size(lines.getLineRight(line) - lines.getLineLeft(line) + 6.dp.toPx(), lines.getLineBottom(line) - lines.getLineTop(line) - 2.dp.toPx())
                drawRoundRect(mark, topLeft, size, CornerRadius(3.dp.toPx()))
            }
        },
    )
}

/** A quiet action under an answer: secondary text, with an icon before it when it has one. */
@Composable
fun Quiet(text: String, icon: Painter? = null, enabled: Boolean = true, onClick: () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(6.dp)).clickable(enabled, role = Role.Button, onClick = onClick)
            .padding(vertical = 4.dp).alpha(if (enabled) 1f else 0.5f),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (icon != null) Icon(icon, null, Modifier.size(16.dp), tint = secondary)
        Text(text, style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** What a screen says in place of what it does not have: loading while [title] is null, otherwise why not. */
@Composable
fun Unavailable(title: String?, description: String? = null, icon: Painter? = null, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
        if (title == null) {
            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (icon != null) Icon(icon, null, Modifier.size(40.dp).padding(bottom = 4.dp), tint = secondary)
                Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                if (description != null) {
                    Text(description, style = MaterialTheme.typography.bodyMedium, color = secondary, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

/** The bar of a pushed screen: its title and the way back. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackBar(title: String, back: () -> Unit, actions: @Composable () -> Unit = {}) {
    TopAppBar(
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = { IconButton(onClick = back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") } },
        actions = { actions() },
        colors = TopAppBarDefaults.topAppBarColors(scrolledContainerColor = MaterialTheme.colorScheme.background),
    )
}

fun Context.copy(text: String) {
    getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Dou", text))
}
