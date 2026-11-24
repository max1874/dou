package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** What the last action answered, shown above the composer: a `/command`'s reply (never in the conversation) or an error. */
data class Line(val text: String, val error: Boolean)

/** Runs the conversation screen's actions and keeps the line their failures leave above the composer. */
class Feedback(private val scope: CoroutineScope) {
    var line by mutableStateOf<Line?>(null)

    fun run(action: suspend () -> Unit) = scope.launch {
        try {
            action()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            line = Line(error.reason(), error = true)
        }
    }
}

/**
 * The message field, with one line above it for what Dou is doing (work elsewhere, the stop button for the task in the
 * conversation) or for the last action's answer. [showTasks] opens the background tasks from that line.
 */
@Composable
fun Composer(conversation: Conversation, feedback: Feedback, showTasks: () -> Unit, modifier: Modifier = Modifier) {
    var text by rememberSaveable { mutableStateOf("") }
    val colors = Dou.colors

    fun send() {
        val message = text.trim()
        if (message.isEmpty() || conversation.client == null) return
        text = ""
        feedback.line = null
        feedback.run {
            try {
                conversation.send(message)?.let { feedback.line = Line(it, error = false) }
            } catch (error: Exception) {
                if (error !is CancellationException) text = message
                throw error
            }
        }
    }

    Column(modifier.padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val shown = feedback.line
        if (shown != null) LineView(shown) { feedback.line = null } else StatusLine(conversation, feedback, showTasks)
        val canSend = text.isNotBlank() && conversation.client != null
        val shape = RoundedCornerShape(24.dp)
        Row(
            Modifier.fillMaxWidth()
                .shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.08f), spotColor = Color.Black.copy(alpha = 0.08f))
                .background(colors.field, shape)
                .border(0.5.dp, colors.line.copy(alpha = 0.7f), shape)
                .padding(start = 12.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val fieldStyle = MaterialTheme.typography.bodyLarge.copy(lineHeight = 20.sp)
            // The mockup's ＋ has nothing behind it yet, so it is drawn and does nothing.
            Box(Modifier.padding(bottom = 5.dp).size(22.dp), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Add, contentDescription = null, tint = colors.sub, modifier = Modifier.size(18.dp))
            }
            BasicTextField(
                value = text,
                onValueChange = { text = it },
                textStyle = fieldStyle.copy(color = colors.text),
                cursorBrush = SolidColor(colors.text),
                maxLines = 6,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                modifier = Modifier.weight(1f).padding(vertical = 6.dp),
                decorationBox = { field ->
                    Box {
                        if (text.isEmpty()) {
                            Text("跟 Dou 说", style = fieldStyle, color = colors.faint, maxLines = 1)
                        }
                        field()
                    }
                },
            )
            Box(
                Modifier.size(32.dp)
                    .alpha(if (canSend) 1f else 0.25f)
                    .background(colors.accent, CircleShape)
                    .clickable(enabled = canSend, role = Role.Button, onClickLabel = "发送", onClick = ::send),
                contentAlignment = Alignment.Center,
            ) {
                Icon(painterResource(R.drawable.ic_arrow_upward), contentDescription = "发送", tint = colors.onAccent, modifier = Modifier.size(16.dp))
            }
        }
    }
}

/** The connection when it is not up, or work running outside this conversation; nothing when Dou is idle. */
@Composable
private fun StatusLine(conversation: Conversation, feedback: Feedback, showTasks: () -> Unit) {
    val colors = Dou.colors
    val current = conversation.current
    val elsewhere = conversation.items.filter { it.isActive && it.id != current?.id }
    val status: Pair<Color, String>? = when (val connection = conversation.connection) {
        Conversation.Connection.Connecting -> Color(0xFFF59E0B) to "正在连接 Dou…"
        is Conversation.Connection.Offline -> MaterialTheme.colorScheme.error to "连不上 Dou：${connection.reason}"
        Conversation.Connection.Online -> elsewhere.firstOrNull()?.let { colors.ok to describe(it, elsewhere.size) }
    }
    if (status == null && current == null) return
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        if (status != null) {
            Row(
                Modifier.weight(1f).clickable(role = Role.Button, onClick = showTasks),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(Modifier.size(6.5.dp).background(status.first, CircleShape))
                Text(status.second, style = MaterialTheme.typography.bodySmall, color = colors.sub, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } else {
            Box(Modifier.weight(1f))
        }
        current?.let { item -> Pill("停止", icon = R.drawable.ic_stop) { feedback.run { conversation.stop(item) } } }
    }
}

private fun describe(item: Item, count: Int): String {
    val doing = if (item.status == Item.Status.QUEUED) "排着队" else if (item.background) "在后台做" else "在做"
    val more = if (count > 1) " · 还有 ${count - 1} 件" else ""
    return "Dou $doing：${item.prompt.lineSequence().firstOrNull().orEmpty()}$more"
}

@Composable
private fun LineView(line: Line, close: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            if (line.error) {
                Notice(R.drawable.ic_error, line.text, MaterialTheme.colorScheme.error)
            } else {
                SelectionContainer {
                    Text(line.text, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub)
                }
            }
        }
        IconButton(onClick = close) {
            Icon(Icons.Filled.Close, contentDescription = "关闭", tint = Dou.colors.sub, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
private fun Notice(icon: Int, text: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(painterResource(icon), contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = color)
    }
}
