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

/** The mockup's colour tokens (~/AI/Artifacts/Dou/UI/Mockups/dou-v2.html), named as it names them. */
@Immutable
data class DouColors(
    val win: Color, val line: Color, val text: Color, val sub: Color, val faint: Color, val sel: Color,
    val user: Color, val userText: Color, val chip: Color, val card: Color, val accent: Color, val onAccent: Color,
    val field: Color, val ok: Color, val hl: Color,
)

private val LightColors = DouColors(
    win = Color(0xFFFFFFFF), line = Color(0xFFECECEE), text = Color(0xFF111111), sub = Color(0xFF77777C),
    faint = Color(0xFFA8A8AD), sel = Color(0xFFEBEBED), user = Color(0xFF111111), userText = Color.White,
    chip = Color.White, card = Color(0xFFFAFAFA), accent = Color(0xFF111111), onAccent = Color.White,
    field = Color.White, ok = Color(0xFF34C759), hl = Color(0xFFFFF1B8),
)

// Dark grey, never black.
private val DarkColors = DouColors(
    win = Color(0xFF1E1E1E), line = Color(0xFF3A3A3C), text = Color(0xFFF4F4F5), sub = Color(0xFF98989D),
    faint = Color(0xFF68686D), sel = Color(0xFF333336), user = Color(0xFFF4F4F5), userText = Color(0xFF111111),
    chip = Color(0xFF1E1E1E), card = Color(0xFF29292B), accent = Color(0xFFF4F4F5), onAccent = Color(0xFF111111),
    field = Color(0xFF29292B), ok = Color(0xFF30D158), hl = Color(0xFF4A4020),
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

// The mockup's sizes: replies 14/1.62, the rest of the conversation 13/1.5, captions 12 and 11, the app bar's name 18.
private val DouTypography = Typography().run {
    copy(
        titleLarge = TextStyle(fontSize = 18.sp, lineHeight = 21.6.sp, fontWeight = FontWeight.Medium),
        bodyLarge = TextStyle(fontSize = 14.sp, lineHeight = 22.7.sp),
        bodyMedium = TextStyle(fontSize = 13.sp, lineHeight = 19.5.sp),
        bodySmall = TextStyle(fontSize = 12.sp, lineHeight = 18.sp),
        labelSmall = TextStyle(fontSize = 11.sp, lineHeight = 16.sp),
    )
}

@Composable
fun DouTheme(dark: Boolean, content: @Composable () -> Unit) {
    val colors = if (dark) DarkColors else LightColors
    CompositionLocalProvider(LocalDouColors provides colors) {
        MaterialTheme(colorScheme = colors.scheme(dark), typography = DouTypography, content = content)
    }
}
