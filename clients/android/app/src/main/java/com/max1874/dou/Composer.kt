package com.max1874.dou

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.TransferableContent
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
 * Where Max talks to Dou (`DESIGN.md`, "大刀阔斧"): one rounded field with no words in it, growing with what he types and
 * holding what he pastes or drops in. Its button sends; with nothing typed while Dou works on something here, it stops that,
 * and with a draft a quieter stop stands beside it. What Dou is doing elsewhere, and whether he can be reached, is on his
 * own page behind his face.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Composer(conversation: Conversation, feedback: Feedback, modifier: Modifier = Modifier) {
    val field = rememberTextFieldState()
    val attachments = conversation.attachments
    val colors = Dou.colors
    val resolver = LocalContext.current.contentResolver
    var dropping by remember { mutableStateOf(false) }

    fun send() {
        val message = field.text.toString().trim()
        val sending = attachments.toList()
        if ((message.isEmpty() && sending.isEmpty()) || conversation.client == null) return
        field.clearText()
        attachments.clear()
        feedback.error = null
        feedback.run {
            try {
                conversation.send(message, attachments = sending)
            } catch (error: Exception) {
                // Give the message back without losing anything typed or pasted since.
                if (error !is CancellationException) {
                    field.setTextAndPlaceCursorAtEnd(listOf(message, field.text.toString()).filter { it.isNotEmpty() }.joinToString("\n"))
                    attachments.addAll(0, sending)
                }
                throw error
            }
        }
    }

    // Pasting, the keyboard's image insertion and a drop all arrive here: anything with an address is read as an attachment,
    // so a picture or file never lands in the field as its URI; plain text goes on into the field.
    val receiver = remember(resolver) {
        object : ReceiveContentListener {
            override fun onDragEnter() { dropping = true }
            override fun onDragExit() { dropping = false }
            override fun onDragEnd() { dropping = false }

            override fun onReceive(transferableContent: TransferableContent): TransferableContent? {
                val type = transferableContent.clipMetadata.clipDescription.let { if (it.mimeTypeCount > 0) it.getMimeType(0) else null }
                return transferableContent.consume { item ->
                    val uri = item.uri ?: return@consume false
                    feedback.run { attachments += withContext(Dispatchers.IO) { Attachment.read(resolver, uri, type) } }
                    true
                }
            }
        }
    }

    Column(modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 14.dp)) {
        // A failure from before the connection came back no longer holds.
        LaunchedEffect(conversation.connection) {
            if (conversation.connection == Conversation.Connection.Online) feedback.error = null
        }
        Presence(feedback.error) { ErrorLine(it) { feedback.error = null } }
        val canSend = (field.text.isNotBlank() || attachments.isNotEmpty()) && conversation.client != null
        val shape = RoundedCornerShape(24.dp)
        val border by animateColorAsState(if (dropping) colors.text else colors.line, Motion.PRESS.spec(), label = "drop")
        Column(
            Modifier.fillMaxWidth()
                .contentReceiver(receiver)
                .shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.08f), spotColor = Color.Black.copy(alpha = 0.08f))
                .background(colors.field, shape)
                .border(if (dropping) 1.5.dp else 1.dp, border, shape)
                .padding(6.dp),
        ) {
            if (attachments.isNotEmpty()) {
                Row(
                    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = 6.dp, top = 6.dp, end = 6.dp, bottom = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    for (attachment in attachments) AttachmentView(attachment) { attachments.remove(attachment) }
                }
            }
            Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                // No placeholder: an empty field beside Dou needs no words saying what it is for (Max, 2026-11-30).
                BasicTextField(
                    state = field,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(lineHeight = 22.sp, color = colors.text),
                    cursorBrush = SolidColor(colors.text),
                    lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                    modifier = Modifier.weight(1f).padding(start = 12.dp, top = 6.dp, bottom = 6.dp),
                )
                // With a draft the stop stays beside 发送, quieter, so stopping never costs what is typed.
                conversation.current?.let { item ->
                    var stopping by remember(item.id) { mutableStateOf(false) }
                    RoundButton(if (stopping) "正在停止" else "停止", quiet = canSend, enabled = !stopping, onClick = {
                        stopping = true
                        feedback.run({ stopping = false }) { conversation.stop(item) }
                    }) { tint ->
                        Swap(stopping, contentAlignment = Alignment.Center) { waiting ->
                            if (waiting) CircularProgressIndicator(Modifier.size(13.dp), color = tint, strokeWidth = 1.5.dp)
                            else Icon(painterResource(R.drawable.ic_stop), contentDescription = null, tint = tint, modifier = Modifier.size(12.dp))
                        }
                    }
                }
                if (conversation.current == null || canSend) {
                    RoundButton("发送", visible = canSend, onClick = ::send) {
                        Icon(painterResource(R.drawable.ic_arrow_upward), contentDescription = null, tint = it, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

/** The field's round button: ink, or [quiet] grey for the stop beside a draft; [visible] false keeps its place empty. */
@Composable
private fun RoundButton(
    label: String,
    quiet: Boolean = false,
    enabled: Boolean = true,
    visible: Boolean = true,
    onClick: () -> Unit,
    icon: @Composable (tint: Color) -> Unit,
) {
    val colors = Dou.colors
    val press = remember { MutableInteractionSource() }
    val pressed by press.collectIsPressedAsState()
    val opacity by animateFloatAsState(if (visible) 1f else 0f, Motion.PRESS.spec(), label = "visible")
    val scale by animateFloatAsState(if (pressed) 0.92f else 1f, Motion.PRESS.spec(), label = "press")
    val fill by animateColorAsState(if (quiet) colors.sel else colors.accent, Motion.PRESS.spec(), label = "fill")
    Box(
        Modifier.size(36.dp)
            .graphicsLayer {
                alpha = opacity
                scaleX = scale
                scaleY = scale
            }
            .clip(CircleShape)
            .background(fill)
            .clickable(press, LocalIndication.current, enabled = enabled && visible, onClickLabel = label, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        icon(if (quiet) colors.text else colors.onAccent)
    }
}

/** A picture as a small thumbnail, a file as its name and size, each with a × that takes it out again. */
@Composable
private fun AttachmentView(attachment: Attachment, remove: () -> Unit) {
    val colors = Dou.colors
    val shape = RoundedCornerShape(12.dp)
    Box {
        if (attachment.preview != null) {
            Image(attachment.preview, attachment.name, Modifier.size(56.dp).clip(shape).border(0.5.dp, colors.line, shape), contentScale = ContentScale.Crop)
        } else {
            Row(
                Modifier.height(56.dp).background(colors.chip, shape).padding(start = 12.dp, end = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(painterResource(R.drawable.ic_doc), contentDescription = null, tint = colors.sub, modifier = Modifier.size(20.dp))
                Column(Modifier.widthIn(max = 160.dp)) {
                    Text(attachment.name, style = MaterialTheme.typography.bodyMedium, color = colors.text, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    Text(attachment.data.size.toLong().sizeText, style = MaterialTheme.typography.bodySmall, color = colors.sub)
                }
            }
        }
        Box(
            Modifier.align(Alignment.TopEnd).offset(6.dp, (-6).dp).size(20.dp)
                .clip(CircleShape)
                .background(colors.accent)
                .border(1.5.dp, colors.field, CircleShape)
                .clickable(onClickLabel = "去掉 ${attachment.name}", role = Role.Button, onClick = remove),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Close, contentDescription = "去掉", tint = colors.onAccent, modifier = Modifier.size(12.dp))
        }
    }
}

@Composable
private fun ErrorLine(text: String, close: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(painterResource(R.drawable.ic_error), contentDescription = null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
            Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
        IconButton(onClick = close) {
            Icon(Icons.Filled.Close, contentDescription = "关闭", tint = Dou.colors.sub, modifier = Modifier.size(18.dp))
        }
    }
}
