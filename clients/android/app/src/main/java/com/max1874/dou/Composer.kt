package com.max1874.dou

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** Runs the conversation screen's actions and keeps why the last one failed, shown above the composer. */
class Feedback(private val scope: CoroutineScope) {
    var error by mutableStateOf<String?>(null)

    /** Runs [action], saying why it failed; [failed] gives the pressed button back. */
    fun run(failed: () -> Unit = {}, action: suspend () -> Unit) = scope.launch {
        try {
            action()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            this@Feedback.error = error.reason()
            failed()
        }
    }
}

/**
 * The message field, with one line above it for what Dou is doing (work elsewhere, the stop button for the task in the
 * conversation) or for the last action's answer. [showTasks] opens the background tasks from that line.
 */
@Composable
fun Composer(conversation: Conversation, feedback: Feedback, showTasks: () -> Unit, showConnection: () -> Unit, modifier: Modifier = Modifier) {
    var text by rememberSaveable { mutableStateOf("") }
    val colors = Dou.colors

    fun send() {
        val message = text.trim()
        if (message.isEmpty() || conversation.client == null) return
        text = ""
        feedback.error = null
        feedback.run {
            try {
                conversation.send(message)
            } catch (error: Exception) {
                // Give the message back without losing anything typed since.
                if (error !is CancellationException) text = if (text.isEmpty()) message else message + "\n" + text
                throw error
            }
        }
    }

    // Each line above the field carries its own gap below, so the gap opens and closes with the line.
    Column(modifier.padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 14.dp)) {
        // A failure from before the connection came back no longer holds.
        LaunchedEffect(conversation.connection) {
            if (conversation.connection == Conversation.Connection.Online) feedback.error = null
        }
        Presence(feedback.error) { ErrorLine(it) { feedback.error = null } }
        val status = status(conversation, showTasks, showConnection)
        val current = conversation.current
        Presence((status to current).takeIf { status != null || current != null }) { (status, current) ->
            StatusLine(status, current, conversation, feedback)
        }
        val canSend = text.isNotBlank() && conversation.client != null
        val shape = RoundedCornerShape(24.dp)
        Row(
            Modifier.fillMaxWidth()
                .shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.08f), spotColor = Color.Black.copy(alpha = 0.08f))
                .background(colors.field, shape)
                .border(0.5.dp, colors.line.copy(alpha = 0.7f), shape)
                .padding(start = 18.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val fieldStyle = MaterialTheme.typography.bodyLarge.copy(lineHeight = 20.sp)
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
            val press = remember { MutableInteractionSource() }
            val pressed by press.collectIsPressedAsState()
            val opacity by animateFloatAsState(if (canSend) 1f else 0.25f, Motion.PRESS.spec(), label = "send")
            val scale by animateFloatAsState(if (pressed) 0.92f else 1f, Motion.PRESS.spec(), label = "press")
            Box(
                Modifier.size(32.dp)
                    .graphicsLayer {
                        alpha = opacity
                        scaleX = scale
                        scaleY = scale
                    }
                    .clip(CircleShape)
                    .background(colors.accent)
                    .clickable(press, LocalIndication.current, enabled = canSend, onClickLabel = "发送", role = Role.Button, onClick = ::send),
                contentAlignment = Alignment.Center,
            ) {
                Icon(painterResource(R.drawable.ic_arrow_upward), contentDescription = "发送", tint = colors.onAccent, modifier = Modifier.size(16.dp))
            }
        }
    }
}

/** What the line above the composer says about Dou, and where tapping it leads. */
private class Status(val dot: Color, val text: String, val tap: () -> Unit)

/**
 * The connection when it is not up, or work running outside this conversation; null when there is nothing to say. Offline,
 * the line reconnects now instead of waiting out the retry; a refused pairing leads to pairing again.
 */
@Composable
private fun status(conversation: Conversation, showTasks: () -> Unit, showConnection: () -> Unit): Status? {
    val current = conversation.current
    val elsewhere = conversation.items.filter { it.isActive && it.id != current?.id }
    return when (val connection = conversation.connection) {
        Conversation.Connection.Connecting -> Status(Color(0xFFF59E0B), "正在连接 Dou…", conversation::retry)
        is Conversation.Connection.Offline ->
            Status(MaterialTheme.colorScheme.error, "连不上 Dou：${connection.reason}", if (connection.unpaired) showConnection else conversation::retry)
        Conversation.Connection.Online -> elsewhere.firstOrNull()?.let { Status(Dou.colors.ok, describe(it, elsewhere.size), showTasks) }
    }
}

/** The status, if any, and the stop button for the task in the conversation. */
@Composable
private fun StatusLine(status: Status?, current: Item?, conversation: Conversation, feedback: Feedback) {
    Row(
        Modifier.fillMaxWidth().padding(bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        if (status != null) {
            Row(
                Modifier.weight(1f).clickable(role = Role.Button, onClick = status.tap),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(Modifier.size(6.5.dp).background(status.dot, CircleShape))
                Text(status.text, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } else {
            Box(Modifier.weight(1f))
        }
        current?.let { item ->
            var stopping by remember(item.id) { mutableStateOf(false) }
            Pill(if (stopping) "正在停止" else "停止", icon = R.drawable.ic_stop, enabled = !stopping) {
                stopping = true
                feedback.run({ stopping = false }) { conversation.stop(item) }
            }
        }
    }
}

private fun describe(item: Item, count: Int): String {
    val doing = if (item.status == Item.Status.QUEUED) "排着队" else if (item.background) "在后台做" else "在做"
    val more = if (count > 1) " · 还有 ${count - 1} 件" else ""
    return "Dou $doing：${item.prompt.lineSequence().firstOrNull().orEmpty()}$more"
}

@Composable
private fun ErrorLine(text: String, close: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Notice(R.drawable.ic_error, text, MaterialTheme.colorScheme.error)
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
