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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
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

/** The message field, with the controls for the task Dou is working on in the conversation and the last action's line. */
@Composable
fun Composer(conversation: Conversation, feedback: Feedback, modifier: Modifier = Modifier) {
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

    Column(modifier.padding(start = 14.dp, end = 14.dp, top = 8.dp, bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val shown = feedback.line
        val connection = conversation.connection
        if (shown != null) {
            LineView(shown) { feedback.line = null }
        } else if (connection is Conversation.Connection.Offline) {
            Notice(R.drawable.ic_wifi_off, "连不上 Dou：${connection.reason}", colors.sub)
        }
        conversation.current?.let { item ->
            Row(Modifier.align(Alignment.End), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill("转到后台") {
                    feedback.run { if (!conversation.background(item)) feedback.line = Line("后台满了，等一个后台任务做完再转。", error = true) }
                }
                Pill("停止", icon = R.drawable.ic_stop) { feedback.run { conversation.stop(item) } }
            }
        }
        val shape = RoundedCornerShape(26.dp)
        Row(
            Modifier.fillMaxWidth()
                .shadow(6.dp, shape, ambientColor = Color.Black.copy(alpha = 0.05f), spotColor = Color.Black.copy(alpha = 0.05f))
                .background(colors.win, shape)
                .border(1.dp, colors.line, shape)
                .padding(7.dp),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 14 sp on a 20 sp line, padded to the send button's 32 dp.
            val fieldStyle = MaterialTheme.typography.bodyLarge.copy(lineHeight = 20.sp)
            // The mockup's ＋ has nothing behind it yet, so it is drawn and does nothing.
            Box(Modifier.padding(bottom = 1.dp).size(30.dp).border(1.dp, colors.line, CircleShape), contentAlignment = Alignment.Center) {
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
                            Text("问 Dou，或者让它记下来…", style = fieldStyle, color = colors.faint, maxLines = 1)
                        }
                        field()
                    }
                },
            )
            Box(
                Modifier.size(32.dp)
                    .background(colors.accent, CircleShape)
                    .clickable(enabled = text.isNotBlank() && conversation.client != null, role = Role.Button, onClickLabel = "发送", onClick = ::send),
                contentAlignment = Alignment.Center,
            ) {
                Icon(painterResource(R.drawable.ic_arrow_upward), contentDescription = "发送", tint = colors.onAccent, modifier = Modifier.size(18.dp))
            }
        }
    }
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
