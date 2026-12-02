package com.max1874.dou

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * Where to find Max's Dou: asked once on first run, and again from Dou's face to pair again or disconnect. The pairing
 * link from the primary Mac's 连接其他设备… is the usual way: the phone's camera opens it in the app, or it is pasted here.
 * An address and token typed in still work, under 手动连接.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectScreen() {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val current = conversation.account
    // Only an account typed in by hand is shown again; a paired one carries its token in the link.
    val typed = current?.takeIf { it.relay == null }
    var link by rememberSaveable { mutableStateOf("") }
    var manual by rememberSaveable { mutableStateOf(typed != null) }
    var address by rememberSaveable { mutableStateOf(typed?.address.orEmpty()) }
    var token by rememberSaveable { mutableStateOf(typed?.token.orEmpty()) }
    var checking by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var forgetting by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboard.current

    // Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    fun attempt(account: () -> Account) {
        checking = true
        scope.launch {
            try {
                val checked = account()
                DouClient.verify(checked)
                error = null
                conversation.use(checked)
                screens.back()
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = failure.reason()
            } finally {
                checking = false
            }
        }
    }

    // Android 17 keeps the home network, where Dou is, closed until this is granted; it is asked for when it is needed,
    // and the attempt goes on either way (a refusal then says where to turn it on).
    val context = LocalContext.current
    var waiting by remember { mutableStateOf<(() -> Account)?>(null) }
    val localNetwork = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        LocalNetwork.allowed = granted
        waiting?.let(::attempt)
        waiting = null
    }

    fun check(account: () -> Account) {
        if (checking || waiting != null) return
        if (Build.VERSION.SDK_INT >= 37 && context.checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) != PackageManager.PERMISSION_GRANTED) {
            waiting = account
            localNetwork.launch(Manifest.permission.ACCESS_LOCAL_NETWORK)
        } else {
            attempt(account)
        }
    }

    // The link carries the token, so it leaves the field as soon as it is read.
    fun pair(text: String) {
        val account = Account.link(text) ?: return run { error = "这不是 Dou 的配对链接。" }
        link = ""
        check { account }
    }

    fun connectManually() {
        if (address.isNotBlank() && token.isNotBlank()) check { Account.parse(address, token) }
    }

    Scaffold(topBar = { if (current == null) LargeTopAppBar(title = { Text("连接 Dou") }) else BackBar("连接 Dou", screens::back) }) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Said first, so a working pairing is not mistaken for one that needs redoing.
            if (current != null) ConnectionState(conversation.connection)
            Text(if (current == null) "主 Mac 上的 Dou" else "重新配对", style = MaterialTheme.typography.labelLarge, color = secondary)
            OutlinedTextField(
                value = link,
                onValueChange = { link = it },
                label = { Text("粘贴配对链接") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { pair(link) }),
                trailingIcon = {
                    if (checking) {
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    } else {
                        IconButton(onClick = {
                            scope.launch {
                                val pasted = clipboard.getClipEntry()?.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text
                                if (pasted.isNullOrBlank()) error = "剪贴板里没有内容" else pair(pasted.toString())
                            }
                        }) { Icon(painterResource(R.drawable.ic_paste), "粘贴配对链接") }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
            Text(
                error ?: "在主 Mac 的 Dou 菜单里选「连接其他设备…」，用手机相机扫出现的配对码，或者粘贴拷贝的链接。只保存在这台手机上。",
                style = MaterialTheme.typography.bodySmall,
                color = if (error != null) Tokens.danger.color else secondary,
            )
            Column {
                TextButton(onClick = { manual = !manual }, Modifier.fillMaxWidth()) {
                    Text("手动连接", Modifier.weight(1f))
                    val angle by animateFloatAsState(if (manual) 180f else 0f, Motion.EXPAND.spec(), label = "chevron")
                    Icon(Icons.Filled.KeyboardArrowDown, null, Modifier.rotate(angle))
                }
                AnimatedVisibility(manual) {
                    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedTextField(
                            value = address,
                            onValueChange = { address = it },
                            label = { Text("地址") },
                            placeholder = { Text("http://10.0.0.2:8686") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Next),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = token,
                            onValueChange = { token = it },
                            label = { Text("口令") },
                            singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                            keyboardActions = KeyboardActions(onDone = { connectManually() }),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Text("扫码最省事：在主 Mac 的 Dou 菜单里选「连接其他设备…」。", style = MaterialTheme.typography.bodySmall, color = secondary)
                        Button(::connectManually, Modifier.fillMaxWidth(), enabled = !checking && address.isNotBlank() && token.isNotBlank()) { Text("连接") }
                    }
                }
            }
            if (current != null) {
                TextButton(onClick = { forgetting = true }, Modifier.fillMaxWidth()) { Text("断开与主 Mac 的连接", color = Tokens.danger.color) }
            }
        }
    }
    if (forgetting) {
        AlertDialog(
            onDismissRequest = { forgetting = false },
            title = { Text("断开与主 Mac 的连接？") },
            text = { Text("之后要在主 Mac 上重新扫配对码才能再连上。") },
            confirmButton = {
                TextButton(onClick = {
                    forgetting = false
                    conversation.forget()
                    screens.reset()
                }) { Text("断开", color = Tokens.danger.color) }
            },
            dismissButton = { TextButton(onClick = { forgetting = false }) { Text("取消") } },
        )
    }
}

/** How the phone stands with the primary Mac's Dou, in one line above re-pairing. */
@Composable
private fun ConnectionState(connection: Conversation.Connection) {
    val (color, text) = when (connection) {
        Conversation.Connection.Online -> Tokens.ok.color to "已连上主 Mac 上的 Dou"
        Conversation.Connection.Connecting -> Color(0xFFF59E0B) to "正在连接主 Mac 上的 Dou…"
        is Conversation.Connection.Offline ->
            Tokens.danger.color to if (connection.unpaired) "这台设备的配对失效了，在下面重新配对。" else "连不上主 Mac 上的 Dou：${connection.reason}"
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        when (connection) {
            Conversation.Connection.Online -> Icon(Icons.Outlined.CheckCircle, null, Modifier.size(20.dp), tint = color)
            Conversation.Connection.Connecting -> CircularProgressIndicator(Modifier.size(18.dp), color, strokeWidth = 2.dp)
            is Conversation.Connection.Offline -> Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = color)
        }
        Text(text, style = MaterialTheme.typography.bodyLarge, color = color)
    }
}
