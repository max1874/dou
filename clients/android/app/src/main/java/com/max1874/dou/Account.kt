package com.max1874.dou

import android.content.Context
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONObject
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.URI
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * How to reach Dou's service and the token it asks for: typed in by hand (an address), or from a pairing link (the home
 * address and the relay). [address] has no trailing slash, and is null when a pairing link names only the relay.
 */
data class Account(val address: String?, val token: String, val relay: Relay? = null) {
    /** Dou at the relay: its ID there and the X25519 public key the channel is encrypted to, in base64url. */
    data class Relay(val url: String, val id: String, val key: String)

    // The token stays out of anything that prints an account.
    override fun toString() = "Account(${address ?: relay?.url})"

    companion object {
        /** The account a pairing link carries: `dou://pair?relay=…&id=…&key=…&lan=…&token=…` (docs/relay.md); null for anything else. */
        fun link(text: String): Account? {
            val uri = Uri.parse(text.trim())
            if (uri.scheme != "dou" || uri.host != "pair") return null
            val relay = uri.getQueryParameter("relay")?.takeIf { it.startsWith("ws://") || it.startsWith("wss://") } ?: return null
            val id = uri.getQueryParameter("id")?.takeIf { it.length == 32 } ?: return null
            val key = uri.getQueryParameter("key")?.takeIf { runCatching { Base64.getUrlDecoder().decode(it).size == 32 }.getOrDefault(false) }
            val token = uri.getQueryParameter("token")?.takeIf { it.isNotEmpty() }
            if (key == null || token == null) return null
            // The home address passes the same check as one typed in; without one the relay is the only way.
            val address = uri.getQueryParameter("lan")?.let { runCatching { parse(it, token).address }.getOrNull() }
            return Account(address, token, Relay(relay.trimEnd('/'), id, key))
        }

        /** An account from what was typed or passed in, or a DouError saying what is wrong with it. */
        fun parse(address: String, token: String): Account {
            var text = address.trim().trimEnd('/')
            if ("://" !in text) text = "http://$text"
            val uri = runCatching { URI(text) }.getOrNull()
            val host = uri?.host
            val scheme = uri?.scheme?.lowercase()
            if (host == null || scheme !in setOf("http", "https")) throw DouError("地址要像 http://10.0.0.2:8686 这样。")
            if (scheme == "http" && !isHomeNetwork(host)) {
                throw DouError("http 只用于家里网络的地址（比如 10.0.0.2、192.168.x.x、xxx.local），口令才不会明文走到外网。")
            }
            return Account(text, token.trim())
        }

        private fun isHomeNetwork(host: String): Boolean {
            val name = host.removeSurrounding("[", "]").lowercase()
            if (name == "localhost" || name.endsWith(".local")) return true
            // Only a literal address counts: a name could point anywhere, and resolving it here would ask DNS.
            if (!name.all { it.isDigit() || it == '.' } && ':' !in name) return false
            val address = runCatching { InetAddress.getByName(name) }.getOrNull() ?: return false
            val (a, b) = address.address.let { (it[0].toInt() and 0xFF) to (it[1].toInt() and 0xFF) }
            return address.isLoopbackAddress || address.isSiteLocalAddress || address.isLinkLocalAddress ||
                // 100.64.0.0/10, where Tailscale numbers its devices; such an address is not reachable from the internet.
                (address is Inet4Address && a == 100 && b in 64..127) ||
                // fc00::/7, unique local IPv6.
                (address is Inet6Address && (a and 0xFE) == 0xFC)
        }
    }
}

/**
 * The account Max gave this phone once, in app-private preferences, sealed with an AES key that lives in the Android
 * keystore and cannot be read out of it. Backups are off for the whole app, and a copy of the file is useless without
 * that key, so the token stays on this phone, as the iPhone keeps it in the keychain this-device-only.
 */
class AccountStore(context: Context) {
    private val preferences = context.getSharedPreferences("dou", Context.MODE_PRIVATE)

    /** An account saved before pairing links (address and token) reads as one without a relay. */
    fun saved(): Account? = runCatching {
        val json = JSONObject(open(preferences.getString(KEY, null) ?: return null))
        val relay = json.optJSONObject("relay")?.let { Account.Relay(it.getString("url"), it.getString("id"), it.getString("key")) }
        Account(json.optString("address").ifEmpty { null }, json.getString("token"), relay)
    }.getOrNull()

    fun save(account: Account) {
        val relay = account.relay?.let { JSONObject().put("url", it.url).put("id", it.id).put("key", it.key) }
        val json = JSONObject().put("address", account.address).put("token", account.token).put("relay", relay)
        if (!preferences.edit().putString(KEY, seal(json.toString())).commit()) throw DouError("口令没存上。")
    }

    fun forget() {
        preferences.edit().remove(KEY).apply()
    }

    private fun seal(text: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key()) }
        return Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(text.toByteArray()))
    }

    private fun open(sealed: String): String {
        val bytes = Base64.getDecoder().decode(sealed)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_BYTES))
        return String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES))
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val KEY = "account"
        const val KEY_ALIAS = "dou.account"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_BYTES = 12
    }
}
