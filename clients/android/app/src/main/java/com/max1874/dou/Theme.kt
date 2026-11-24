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
    win = Color(0xFFFFFFFF), line = Color(0xFFE5E5E5), text = Color(0xFF0D0D0D), sub = Color(0xFF5D5D5D),
    faint = Color(0xFF8F8F8F), sel = Color(0xFFEBEBED), user = Color(0xFFF4F4F4), userText = Color(0xFF0D0D0D),
    chip = Color(0xFFF4F4F4), card = Color(0xFFF9F9F9), accent = Color(0xFF0D0D0D), onAccent = Color.White,
    field = Color(0xFFFFFFFF), ok = Color(0xFF34C759), hl = Color(0xFFFFF1B8),
)

// The same neutral dark surface as the Mac and iPhone apps (direction C, `DESIGN.md`).
private val DarkColors = DouColors(
    win = Color(0xFF161616), line = Color(0xFF2E2E2E), text = Color(0xFFECECEC), sub = Color(0xFFB4B4B4),
    faint = Color(0xFF8E8E8E), sel = Color(0xFF2A2A2C), user = Color(0xFF262626), userText = Color(0xFFECECEC),
    chip = Color(0xFF262626), card = Color(0xFF1C1C1C), accent = Color(0xFFECECEC), onAccent = Color(0xFF0D0D0D),
    field = Color(0xFF1E1E1E), ok = Color(0xFF30D158), hl = Color(0xFF4A4020),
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
