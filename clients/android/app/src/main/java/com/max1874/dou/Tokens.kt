// Generated from design/tokens.json by scripts/tokens.ts. Do not edit.
package com.max1874.dou

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

object Tokens {
    class Pair(val light: Color, val dark: Color)

    val ink = Pair(Color(0xFF141414), Color(0xFFF5F5F5))
    val inkStrong = Pair(Color(0xBD141414), Color(0xBDF5F5F5))
    val inkSoft = Pair(Color(0x99141414), Color(0x99F5F5F5))
    val inkFaint = Pair(Color(0x5C141414), Color(0x5CF5F5F5))
    val line = Pair(Color(0x1F141414), Color(0x1FF5F5F5))
    val lineSoft = Pair(Color(0x14141414), Color(0x14F5F5F5))
    val chosen = Pair(Color(0x1A141414), Color(0x1AF5F5F5))
    val quiet = Pair(Color(0x0F141414), Color(0x0FF5F5F5))
    val window = Pair(Color(0xFFF7F7F7), Color(0xFF191919))
    val raised = Pair(Color(0xFFFCFCFC), Color(0xFF212121))
    val marked = Pair(Color(0xFFFFEFA6), Color(0xFF5C4B14))
    val code = Pair(Color(0xFFEDEDED), Color(0xFF262626))
    val ok = Pair(Color(0xFF248A5C), Color(0xFF4CC38A))
    val danger = Pair(Color(0xFFB93A2C), Color(0xFFF0776A))

    val column = 680.dp
    val boxRadius = 8.dp
    val fieldRadius = 22.dp
    val exchangeGap = 22.dp
    val thumbnail = 160.dp

    object Duration {
        const val press = 120
        const val swap = 180
        const val presence = 240
        const val expand = 260
        const val panel = 300
        const val slide = 220
    }
}
