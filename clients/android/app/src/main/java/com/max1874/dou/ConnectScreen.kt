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
 * Where to find Max's Dou: asked once on first run, and again from the conversation to change or forget it. [back] and
 * [forget] are there only when an account is already saved.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectScreen(current: Account?, connect: (Account) -> Unit, back: (() -> Unit)? = null, forget: (() -> Unit)? = null) {
    var address by rememberSaveable { mutableStateOf(current?.address.orEmpty()) }
    var token by rememberSaveable { mutableStateOf(current?.token.orEmpty()) }
    var checking by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboard.current

    // Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    fun check() {
        if (checking || address.isBlank() || token.isBlank()) return
        checking = true
        scope.launch {
            try {
                val account = Account.parse(address, token)
                DouClient(account).snapshot()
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

    Scaffold(topBar = { if (back == null) LargeTopAppBar(title = { Text("连接 Dou") }) else BackTopBar("连接 Dou", back) }) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("Mac mini 上的 Dou", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
                keyboardActions = KeyboardActions(onDone = { check() }),
                trailingIcon = {
                    IconButton(onClick = {
                        scope.launch {
                            clipboard.getClipEntry()?.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.let { token = it.toString().trim() }
                        }
                    }) {
                        Icon(painterResource(R.drawable.ic_paste), contentDescription = "粘贴口令")
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
            val message = error
            Text(
                message ?: "地址和口令在 Mac mini 上 Dou 状态目录的 app.json 里。口令只存在这台手机上，用系统密钥库加密。",
                style = MaterialTheme.typography.bodySmall,
                color = if (message != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = ::check, enabled = !checking && address.isNotBlank() && token.isNotBlank(), modifier = Modifier.fillMaxWidth()) {
                if (checking) {
                    CircularProgressIndicator(Modifier.size(ButtonDefaults.IconSize), strokeWidth = 2.dp)
                } else {
                    Text("连接")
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
