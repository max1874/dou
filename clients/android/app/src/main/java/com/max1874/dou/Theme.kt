package com.max1874.dou

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/**
 * The same colours as the Apple apps (`DESIGN.md`, "大刀阔斧"): neutral greys, a bubble for each side ([bubble] Dou's,
 * [user] Max's), ink, and one mark, [hl], the highlighter over a line quoted from the notes. Where the Mac lays a
 * translucent grey over the page ([chip], [sel], [line]), these are that grey already laid over it, so Material's
 * dialogs and menus drawn from them stay opaque.
 */
@Immutable
data class DouColors(
    val win: Color, val line: Color, val text: Color, val sub: Color, val faint: Color, val sel: Color,
    val bubble: Color, val user: Color, val chip: Color, val card: Color, val accent: Color, val onAccent: Color,
    val field: Color, val ok: Color, val hl: Color,
)

private val LightColors = DouColors(
    win = Color(0xFFFFFFFF), line = Color(0xFFE8E8EA), text = Color(0xFF1D1D1F), sub = Color(0xFF6E6E73),
    faint = Color(0xFF6E6E73), sel = Color(0xFFEDEDEE), bubble = Color(0xFFF0F0F2), user = Color(0xFFE3E3E8),
    chip = Color(0xFFF4F4F4), card = Color(0xFFF9F9FA), accent = Color(0xFF1D1D1F), onAccent = Color(0xFFFAFAFA),
    field = Color(0xFFFFFFFF), ok = Color(0xFF2F9E6B), hl = Color(0xFFFFEFA6),
)

private val DarkColors = DouColors(
    win = Color(0xFF161616), line = Color(0xFF292929), text = Color(0xFFF2F2F2), sub = Color(0xFF9B9B9B),
    faint = Color(0xFF9B9B9B), sel = Color(0xFF2D2D2D), bubble = Color(0xFF262626), user = Color(0xFF3A3A3C),
    chip = Color(0xFF242424), card = Color(0xFF1F1F1F), accent = Color(0xFFF2F2F2), onAccent = Color(0xFF1D1D1F),
    field = Color(0xFF1F1F1F), ok = Color(0xFF4CC38A), hl = Color(0xFF524417),
)

private val LocalDouColors = staticCompositionLocalOf { LightColors }

object Dou {
    val colors: DouColors @Composable get() = LocalDouColors.current
}

/** Material's roles drawn from the same tokens, so stock components (sheets, dialogs, lists, fields) match the mockup. */
private fun DouColors.scheme(dark: Boolean) = (if (dark) darkColorScheme() else lightColorScheme()).copy(
    primary = accent, onPrimary = onAccent, inversePrimary = onAccent,
    secondary = sub, onSecondary = win, secondaryContainer = sel, onSecondaryContainer = text,
    tertiary = sub, onTertiary = win,
    background = win, onBackground = text, surface = win, onSurface = text,
    surfaceVariant = sel, onSurfaceVariant = sub, surfaceTint = Color.Transparent,
    outline = faint, outlineVariant = line,
    surfaceBright = win, surfaceDim = sel,
    surfaceContainerLowest = win, surfaceContainerLow = win, surfaceContainer = card,
    surfaceContainerHigh = if (dark) field else sel, surfaceContainerHighest = sel,
)

// 16 sp body, the phone's step up from the Mac's 15 pt bubbles.
private val DouTypography = Typography().run {
    copy(
        titleLarge = TextStyle(fontSize = 18.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
        bodyLarge = TextStyle(fontSize = 16.sp, lineHeight = 24.sp),
        bodyMedium = TextStyle(fontSize = 14.5.sp, lineHeight = 21.sp),
        bodySmall = TextStyle(fontSize = 12.5.sp, lineHeight = 18.sp),
        labelSmall = TextStyle(fontSize = 11.5.sp, lineHeight = 16.sp),
    )
}

@Composable
fun DouTheme(dark: Boolean, content: @Composable () -> Unit) {
    val colors = if (dark) DarkColors else LightColors
    CompositionLocalProvider(LocalDouColors provides colors) {
        MaterialTheme(colorScheme = colors.scheme(dark), typography = DouTypography, content = content)
    }
}
