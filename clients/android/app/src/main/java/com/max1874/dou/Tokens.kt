// The look this app was paused with (2026-12-10); design/tokens.json has moved on.
package com.max1874.dou

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

object Tokens {
    class Pair(val light: Color, val dark: Color)

    val canvas = Pair(Color(0xFFFBFBFB), Color(0xFF18181A))
    val bubble = Pair(Color(0xFFF0F0F2), Color(0xFF2C2C2E))
    val userBubble = Pair(Color(0xFFD4EAFF), Color(0xFF1C344D))
    val replyBubble = Pair(Color(0xFFEDEEEF), Color(0xFF242426))
    val marked = Pair(Color(0xFFFFEFA6), Color(0xFF5C4B14))
    val field = Pair(Color(0xFFF7F7F8), Color(0xFF222224))
    val code = Pair(Color(0xFFF5F5F7), Color(0xFF242426))
    val ok = Pair(Color(0xFF248A5C), Color(0xFF4CC38A))
    val danger = Pair(Color(0xFFB93A2C), Color(0xFFF0776A))

    val column = 680.dp
    val bubbleRadius = 18.dp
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
