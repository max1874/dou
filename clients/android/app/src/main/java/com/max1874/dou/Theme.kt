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
 * The same colours as the Apple apps (`DESIGN.md`, "划线"): a white page, warm greys, ink, and one mark, [hl], the
 * highlighter over a line quoted from the notes. The names are the first mockup's.
 */
@Immutable
data class DouColors(
    val win: Color, val line: Color, val text: Color, val sub: Color, val faint: Color, val sel: Color,
    val user: Color, val userText: Color, val chip: Color, val card: Color, val accent: Color, val onAccent: Color,
    val field: Color, val ok: Color, val hl: Color,
)

private val LightColors = DouColors(
    win = Color(0xFFFFFFFF), line = Color(0xFFE9E7E3), text = Color(0xFF1C1B1A), sub = Color(0xFF66635D),
    faint = Color(0xFF76736D), sel = Color(0xFFECEAE6), user = Color(0xFFF3F1ED), userText = Color(0xFF1C1B1A),
    chip = Color(0xFFF3F1ED), card = Color(0xFFFAF9F7), accent = Color(0xFF1C1B1A), onAccent = Color(0xFFFAFAF8),
    field = Color(0xFFFFFFFF), ok = Color(0xFF2F9E6B), hl = Color(0xFFFFEFA6),
)

private val DarkColors = DouColors(
    win = Color(0xFF191817), line = Color(0xFF2F2E2C), text = Color(0xFFEDEBE7), sub = Color(0xFFA5A29B),
    faint = Color(0xFF8F8C85), sel = Color(0xFF2B2A28), user = Color(0xFF2B2A28), userText = Color(0xFFEDEBE7),
    chip = Color(0xFF2B2A28), card = Color(0xFF1F1E1D), accent = Color(0xFFEDEBE7), onAccent = Color(0xFF1C1B1A),
    field = Color(0xFF222120), ok = Color(0xFF4CC38A), hl = Color(0xFF524417),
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

// 15 sp body on 23 sp baseline step, matching iOS & macOS typography.
private val DouTypography = Typography().run {
    copy(
        titleLarge = TextStyle(fontSize = 18.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
        bodyLarge = TextStyle(fontSize = 15.sp, lineHeight = 23.sp),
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
