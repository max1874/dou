package com.max1874.dou

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * Where to find Max's Dou: asked once on first run, and again from the conversation to change or forget it. The pairing
 * link from the Mac mini's 连接手机… is the usual way: the phone's camera opens it in the app, or it is pasted here. An
 * address and token typed in still work, under 手动连接. [back] and [forget] are there only when an account is already saved.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectScreen(current: Account?, connect: (Account) -> Unit, back: (() -> Unit)? = null, forget: (() -> Unit)? = null) {
    // Only an account typed in by hand is shown again; a paired one carries its token in the link.
    val typed = current?.takeIf { it.relay == null }
    var link by rememberSaveable { mutableStateOf("") }
    var manual by rememberSaveable { mutableStateOf(typed != null) }
    var address by rememberSaveable { mutableStateOf(typed?.address.orEmpty()) }
    var token by rememberSaveable { mutableStateOf(typed?.token.orEmpty()) }
    var checking by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboard.current

    // Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    fun check(account: () -> Account) {
        if (checking) return
        checking = true
        scope.launch {
            try {
                val account = account()
                DouClient.connect(account).use { it.snapshot() }
                error = null
                connect(account)
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = failure.reason()
            } finally {
                checking = false
            }
        }
    }

    // The link carries the token, so it leaves the field as soon as it is read.
    fun pair(text: String) {
        val account = Account.link(text)
        if (account == null) {
            error = "这不是 Dou 的连接链接。"
            return
        }
        link = ""
        check { account }
    }

    fun connectManually() {
        if (address.isNotBlank() && token.isNotBlank()) check { Account.parse(address, token) }
    }

    Scaffold(topBar = { if (back == null) LargeTopAppBar(title = { Text("连接 Dou") }) else BackTopBar("连接 Dou", back) }) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("Mac mini 上的 Dou", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            OutlinedTextField(
                value = link,
                onValueChange = { link = it },
                label = { Text("粘贴连接链接") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { pair(link) }),
                trailingIcon = {
                    if (checking) {
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    } else {
                        IconButton(onClick = {
                            scope.launch {
                                clipboard.getClipEntry()?.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.let { pair(it.toString()) }
                            }
                        }) {
                            Icon(painterResource(R.drawable.ic_paste), contentDescription = "粘贴连接链接")
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
            val message = error
            Text(
                message ?: "在 Mac mini 的 Dou 里选「连接手机…」，用手机相机扫出现的码，或者粘贴拷贝的链接。它只存在这台手机上，用系统密钥库加密。",
                style = MaterialTheme.typography.bodySmall,
                color = if (message != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            TextButton(onClick = { manual = !manual }, modifier = Modifier.fillMaxWidth()) {
                Text("手动连接", Modifier.weight(1f))
                Icon(if (manual) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = null)
            }
            if (manual) {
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
                Text(
                    "地址和口令在 Mac mini 上 Dou 状态目录的 app.json 里。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Button(
                    onClick = ::connectManually,
                    enabled = !checking && address.isNotBlank() && token.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (checking) {
                        CircularProgressIndicator(Modifier.size(ButtonDefaults.IconSize), strokeWidth = 2.dp)
                    } else {
                        Text("连接")
                    }
                }
            }
            if (forget != null) {
                TextButton(
                    onClick = forget,
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("忘记这个 Dou") }
            }
        }
    }
}
