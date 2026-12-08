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
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val conversation: Conversation by viewModels {
        viewModelFactory { initializer { Conversation(AccountStore(applicationContext), applicationContext.cacheDir) } }
    }
    private val screens: Screens by viewModels()
    /** Asked once per launch; after a refusal the status line says where to turn it on. */
    private var askedLocalNetwork = false
    private val localNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        LocalNetwork.allowed = granted
        if (granted) conversation.retry()
        opening?.let(::verify)
        opening = null
    }
    /** A pairing link waiting for the home network to be allowed before it is tried. */
    private var opening: Account? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) {
            useDevelopmentAccount()
            pair(intent)
            // Debug builds only: `--es show schedule|job:<text>|note:<path>:<line>|search:<text>|account` opens that screen.
            if (debuggable) intent.getStringExtra("show")?.let { screens.rehearse(it, conversation) }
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

    /**
     * A pairing link from the system camera, or any app, is the whole account. It is tried first, as one pasted in is, and
     * replaces a pairing already there only once Max says so.
     */
    private fun pair(intent: Intent) {
        val link = intent.dataString ?: return
        val account = Account.link(link)
        if (account == null) {
            screens.opened = Opened.Failed("这不是 Dou 的配对链接。")
            return
        }
        if (account == conversation.account) return
        // The link is tried at home first, so the home network is asked for first, as a link pasted in the app does.
        if (Build.VERSION.SDK_INT >= 37 && account.address != null &&
            checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) != PackageManager.PERMISSION_GRANTED) {
            askedLocalNetwork = true
            opening = account
            localNetwork.launch(Manifest.permission.ACCESS_LOCAL_NETWORK)
        } else {
            verify(account)
        }
    }

    private fun verify(account: Account) {
        // The screens' scope, so turning the phone while the link is tried does not drop it.
        screens.viewModelScope.launch {
            try {
                DouClient.verify(account)
                if (conversation.account == null) screens.adopt(account, conversation) else screens.opened = Opened.Replace(account)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                screens.opened = Opened.Failed(error.reason())
            }
        }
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
