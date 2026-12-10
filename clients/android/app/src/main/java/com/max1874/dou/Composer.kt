package com.max1874.dou

import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.TransferableContent
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Where Max talks to Dou: one field floating over the foot of the conversation, growing with what he types, holding what
 * he pasted or added with its + above the words. Its button sends; with nothing to send while Dou works on something here, the same button
 * stops that, and with a draft the stop stays beside it, so stopping never costs what is typed. In a thread it only answers
 * what [answering] asked: words, nothing to stop.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Composer(modifier: Modifier = Modifier, answering: Item? = null) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val field = rememberTextFieldState()
    val attachments = conversation.attachments
    val resolver = LocalContext.current.contentResolver
    val canSend = field.text.isNotBlank() || (answering == null && attachments.isNotEmpty())
    val current = conversation.current.takeIf { answering == null }

    fun send() {
        if (!canSend) return
        val words = field.text.toString()
        field.clearText()
        if (answering != null) {
            screens.attempt({ field.setTextAndPlaceCursorAtEnd(words) }) { conversation.answer(answering, words.trim()) }
            return
        }
        val sending = attachments.toList()
        attachments.clear()
        // Not sent: the words and attachments come back, before anything typed or pasted since.
        screens.attempt({
            field.setTextAndPlaceCursorAtEnd(listOf(words, field.text.toString()).filter { it.isNotEmpty() }.joinToString("\n"))
            attachments.addAll(0, sending)
        }) { conversation.send(words.trim(), attachments = sending) }
    }

    // Pasting and the keyboard's image insertion arrive here: anything with an address is read as an attachment, so a
    // picture or file never lands in the field as its URI; plain text goes on into the field.
    val receiver = remember(resolver) {
        ReceiveContentListener { content: TransferableContent ->
            val type = content.clipMetadata.clipDescription.let { if (it.mimeTypeCount > 0) it.getMimeType(0) else null }
            content.consume { item ->
                val uri = item.uri ?: return@consume false
                screens.attempt { attachments += withContext(Dispatchers.IO) { Attachment.read(resolver, uri, type) } }
                true
            }
        }
    }

    val shape = RoundedCornerShape(Tokens.fieldRadius)
    // What goes with the words spans the field above them; the + stays at the foot beside the words, as the send does.
    Column(
        modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 8.dp)
            .wrapContentWidth().widthIn(max = Tokens.column).fillMaxWidth()
            .dropShadow(shape, Shadow(10.dp, Color.Black.copy(alpha = 0.08f), offset = DpOffset(0.dp, 3.dp)))
            .background(Tokens.field.color, shape)
            .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .then(if (answering == null) Modifier.contentReceiver(receiver) else Modifier)
            .padding(start = if (answering == null) 6.dp else 16.dp, end = 6.dp, top = 6.dp, bottom = 6.dp)
            .animateContentSize(Motion.PRESENCE.spec()),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (answering == null && attachments.isNotEmpty()) {
            FlowRow(Modifier.padding(start = 10.dp, top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (attachment in attachments) Pending(attachment) { attachments.remove(attachment) }
            }
        }
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (answering == null) AttachMenu { attachments += it }
            // No placeholder: an empty field beside Dou needs no words saying what it is for.
            BasicTextField(
                state = field,
                modifier = Modifier.weight(1f).heightIn(min = 36.dp).wrapContentHeight().padding(vertical = 6.dp)
                    .semantics { contentDescription = "消息" },
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            )
            if (current != null) {
                var stopping by remember(current.id) { mutableStateOf(false) }
                RoundButton(R.drawable.ic_stop, "停止", prominent = !canSend, enabled = !stopping, iconSize = 12) {
                    stopping = true
                    screens.attempt({ stopping = false }) { conversation.stop(current) }
                }
            }
            if (current == null || canSend) RoundButton(R.drawable.ic_arrow_upward, "发送", prominent = canSend, enabled = canSend, onClick = ::send)
        }
    }
}

@Composable
private fun RoundButton(icon: Int, label: String, prominent: Boolean, enabled: Boolean, iconSize: Int = 18, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(36.dp).clip(CircleShape)
            .background(if (prominent) colors.primary else colors.onSurface.copy(alpha = 0.08f))
            .clickable(enabled, onClickLabel = label, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), null, Modifier.size(iconSize.dp), tint = if (prominent) colors.onPrimary else secondary)
    }
}

/**
 * The + before the words, as ChatGPT's phone app has it: a photo taken now, pictures from the system's photo picker, or
 * files. What it brings joins the attachments as a paste would, so it is sent the same way.
 */
@Composable
private fun AttachMenu(attach: (List<Attachment>) -> Unit) {
    val context = LocalContext.current
    val screens = LocalScreens.current
    var open by remember { mutableStateOf(false) }
    // Where the camera writes the photo; kept across the camera app replacing this activity.
    var shot by rememberSaveable { mutableStateOf<Uri?>(null) }
    fun read(uris: List<Uri>) {
        if (uris.isNotEmpty()) screens.attempt { attach(withContext(Dispatchers.IO) { uris.map { Attachment.read(context.contentResolver, it, null) } }) }
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken -> shot?.takeIf { taken }?.let { read(listOf(it)) } }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { read(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { read(it) }
    Box {
        Box(
            Modifier.size(36.dp).clip(CircleShape).clickable(onClickLabel = "添加照片或文件", role = Role.Button) { open = true }
                .semantics { contentDescription = "添加照片或文件" },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.Add, null, Modifier.size(22.dp), tint = secondary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
                DropdownMenuItem(text = { Text("拍照") }, onClick = {
                    open = false
                    val photo = File(context.cacheDir, "camera").apply { mkdirs() }.resolve("照片.jpg")
                    shot = FileProvider.getUriForFile(context, "${context.packageName}.files", photo).also { camera.launch(it) }
                })
            }
            DropdownMenuItem(text = { Text("照片") }, onClick = {
                open = false
                photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            })
            DropdownMenuItem(text = { Text("文件") }, onClick = {
                open = false
                files.launch(arrayOf("*/*"))
            })
        }
    }
}

/** What is about to go with the words: a picture as a thumbnail, a file by name, each with a × to take it out. */
@Composable
private fun Pending(attachment: Attachment, remove: () -> Unit) {
    Box {
        if (attachment.preview != null) {
            Image(attachment.preview, attachment.name, Modifier.size(56.dp).clip(RoundedCornerShape(10.dp)), contentScale = ContentScale.Crop)
        } else {
            FileChip(attachment.name, attachment.data.size.toLong().sizeText)
        }
        Box(
            Modifier.align(Alignment.TopEnd).offset(5.dp, (-5).dp).size(20.dp).clip(CircleShape)
                .background(MaterialTheme.colorScheme.primary)
                .clickable(onClickLabel = "去掉 ${attachment.name}", role = Role.Button, onClick = remove),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.Close, "去掉 ${attachment.name}", Modifier.size(13.dp), tint = MaterialTheme.colorScheme.onPrimary)
        }
    }
}
