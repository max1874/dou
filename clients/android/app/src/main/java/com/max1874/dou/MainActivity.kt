package com.max1874.dou

import android.Manifest
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory

class MainActivity : ComponentActivity() {
    private val conversation: Conversation by viewModels {
        viewModelFactory { initializer { Conversation(AccountStore(applicationContext)) } }
    }
    private val screens: Screens by viewModels()
    /** Asked once per launch; after a refusal the status line says where to turn it on. */
    private var askedLocalNetwork = false
    private val localNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        LocalNetwork.allowed = granted
        if (granted) conversation.retry()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) {
            useDevelopmentAccount()
            pair(intent)
        }
        // Debug builds only: `--es theme dark|light` forces the app's theme, so both themes can be checked without
        // changing the phone's settings.
        val dark = if (debuggable) intent.getStringExtra("theme")?.let { it == "dark" } else null
        setContent { DouApp(conversation, screens, dark) }
    }

    override fun onStart() {
        super.onStart()
        // Android 17 blocks the home network, where Dou is, until this is granted, and it can be revoked in Settings while
        // the app is away, so it is checked on every return. It is asked for once per launch and only when there is a home
        // address to reach: after a refusal the status line says where to turn it on. Below Android 17 INTERNET is enough.
        if (Build.VERSION.SDK_INT >= 37) {
            LocalNetwork.allowed = checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) == PackageManager.PERMISSION_GRANTED
            if (!LocalNetwork.allowed && !askedLocalNetwork && conversation.account?.address != null) {
                askedLocalNetwork = true
                localNetwork.launch(Manifest.permission.ACCESS_LOCAL_NETWORK)
            }
        }
        conversation.resume()
    }

    override fun onStop() {
        if (!isChangingConfigurations) conversation.pause()
        super.onStop()
    }

    // The activity is single-task, so a link opened while the app runs arrives here rather than in a second copy of it.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        pair(intent)
    }

    /** A pairing link from the system camera, or any app, is the whole account. */
    private fun pair(intent: Intent) {
        val account = intent.dataString?.let { Account.link(it) } ?: return
        runCatching { conversation.use(account) }
        screens.reset()
    }

    private val debuggable get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    /**
     * Debug builds only: points the app at a development Dou without typing, and saves it as if typed.
     * `adb shell am start -S -n com.max1874.dou/.MainActivity --es address http://<mac>:<port> --es token <token>`
     */
    private fun useDevelopmentAccount() {
        if (!debuggable) return
        val address = intent.getStringExtra("address") ?: return
        val token = intent.getStringExtra("token") ?: return
        runCatching { conversation.use(Account.parse(address, token)) }
    }
}
