package com.max1874.dou

import android.os.SystemClock
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.SendChannel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import java.io.IOException
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Dou through the relay (docs/relay.md): one WebSocket to Dou's ID, end-to-end encrypted to Dou's key, carrying the app
 * interface's requests as JSON with ids. The relay forwards the frames and cannot read them. OkHttp calls the listener on
 * one reader thread; what it shares with callers is guarded by [lock].
 */
class RelayChannel private constructor(private val token: String, private val key: ByteArray) : WebSocketListener(), Transport {
    private val mine = KeyPairGenerator.getInstance("XDH").generateKeyPair()
    private val ready = CompletableDeferred<Unit>()
    private val lock = Any()
    @Volatile private var socket: WebSocket? = null
    private lateinit var sending: SecretKeySpec
    private lateinit var receiving: SecretKeySpec
    private var sent = 0L
    private var received = 0L
    private var lastId = 0
    private val answers = HashMap<Int, CompletableDeferred<JSONObject>>()
    private val streams = HashMap<Int, SendChannel<Pair<String, JSONObject>>>()
    private var failure: Exception? = null
    @Volatile private var heard = SystemClock.elapsedRealtime()

    // The relay sends an empty frame every 25 s, so a quiet socket is a dead one.
    private val watch = CoroutineScope(Dispatchers.IO).launch {
        while (true) {
            delay(10_000)
            if (SystemClock.elapsedRealtime() - heard > SILENCE) fail(DouError("连接没有动静了。"))
        }
    }

    override suspend fun call(method: String, path: String, body: JSONObject?): JSONObject {
        val answer = CompletableDeferred<JSONObject>()
        val id = request(method, path, body) { answers[it] = answer }
        val message = try {
            answer.await()
        } finally {
            synchronized(lock) { answers.remove(id) }
        }
        val status = message.getInt("status")
        if (status != 200) throw refusal(status, message.optJSONObject("body"))
        return message.optJSONObject("body") ?: JSONObject()
    }

    // The reader thread must not wait for the conversation, and trySend drops an event when the buffer is full, so it has no bound.
    override fun events(): Flow<Pair<String, JSONObject>> = callbackFlow {
        val id = request("GET", "/v1/events", null) { streams[it] = channel }
        awaitClose { synchronized(lock) { streams.remove(id) } }
    }.buffer(Channel.UNLIMITED)

    override fun close() = fail(DouError("连接断了。"))

    /** Registering a request and sending it in one step keeps the frames in the order of their nonces. */
    private fun request(method: String, path: String, body: JSONObject?, register: (Int) -> Unit): Int = synchronized(lock) {
        failure?.let { throw it }
        val id = ++lastId
        register(id)
        val message = JSONObject().put("id", id).put("method", method).put("path", path).put("token", token).put("body", body)
        socket!!.send(crypt(Cipher.ENCRYPT_MODE, sending, sent++, message.toString().toByteArray()).toByteString())
        id
    }

    override fun onOpen(webSocket: WebSocket, response: Response) {
        webSocket.send(mine.public.encoded.let { it.copyOfRange(it.size - 32, it.size) }.toByteString())
    }

    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
        heard = SystemClock.elapsedRealtime()
        if (bytes.size == 0) return
        if (!ready.isCompleted) return handshake(bytes.toByteArray())
        val opened = try {
            crypt(Cipher.DECRYPT_MODE, receiving, received++, bytes.toByteArray())
        } catch (_: AEADBadTagException) {
            return fail(DouError("收到的数据打不开。"))
        }
        receive(JSONObject(String(opened)))
    }

    // The relay closes a phone's socket with 4004 when Dou is not connected to it.
    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = fail(DouError(if (code == 4004) "Dou 现在不在线。" else "连接断了。"))

    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = fail(t as? Exception ?: IOException(t))

    /** Dou's fresh key: keys from it and from Dou's static key, so only Dou can read the channel and a replay derives others. */
    private fun handshake(theirs: ByteArray) {
        val keys = hkdf(agree(key) + agree(theirs))
        sending = SecretKeySpec(keys, 0, 32, "ChaCha20")
        receiving = SecretKeySpec(keys, 32, 32, "ChaCha20")
        ready.complete(Unit)
    }

    private fun agree(public: ByteArray): ByteArray = KeyAgreement.getInstance("XDH").run {
        init(mine.private)
        doPhase(KeyFactory.getInstance("XDH").generatePublic(X509EncodedKeySpec(X509 + public)), true)
        generateSecret()
    }

    /** A response answers its request; an event, or a refusal, goes to the stream that asked. */
    private fun receive(message: JSONObject) {
        val id = message.optInt("id")
        synchronized(lock) {
            if (message.has("event")) {
                message.optJSONObject("data")?.let { streams[id]?.trySend(message.getString("event") to it) }
            } else if (answers.remove(id)?.complete(message) == null) {
                val status = message.optInt("status")
                if (status != 200) streams.remove(id)?.close(refusal(status, message.optJSONObject("body")))
            }
        }
    }

    private fun fail(error: Exception) {
        synchronized(lock) {
            if (failure != null) return
            failure = error
            watch.cancel()
            socket?.cancel()
            ready.completeExceptionally(error)
            answers.values.forEach { it.completeExceptionally(error) }
            streams.values.forEach { it.close(error) }
            answers.clear()
            streams.clear()
        }
    }

    companion object {
        private val http = OkHttpClient()
        private const val SILENCE = 70_000L

        // An X25519 public key in X.509 form is this fixed prefix and the raw 32 bytes, which is what goes on the wire.
        private val X509 = byteArrayOf(0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x6e, 0x03, 0x21, 0x00)

        /** Connects and makes the handshake; the channel is returned once both sides hold the keys. */
        suspend fun open(relay: Account.Relay, token: String): RelayChannel {
            val channel = RelayChannel(token, Base64.getUrlDecoder().decode(relay.key))
            channel.socket = http.newWebSocket(Request.Builder().url("${relay.url}/phone/${relay.id}").build(), channel)
            try {
                withTimeoutOrNull(10_000) { channel.ready.await() } ?: throw SocketTimeoutException()
            } catch (error: Throwable) {
                channel.close()
                throw error
            }
            return channel
        }

        /** HKDF-SHA256 (RFC 5869) with the protocol's salt and no info, 64 bytes: phone→Dou key, then Dou→phone. */
        private fun hkdf(secret: ByteArray): ByteArray = Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec("dou-relay-1".toByteArray(), "HmacSHA256"))
            init(SecretKeySpec(doFinal(secret), "HmacSHA256"))
            val first = doFinal(byteArrayOf(1))
            first + doFinal(first + byteArrayOf(2))
        }

        /** ChaCha20-Poly1305 with the frame's counter as the nonce: 4 zero bytes, then 8 big-endian. */
        private fun crypt(mode: Int, key: SecretKeySpec, counter: Long, data: ByteArray): ByteArray =
            Cipher.getInstance("ChaCha20/Poly1305/NoPadding").run {
                init(mode, key, IvParameterSpec(ByteBuffer.allocate(12).putLong(4, counter).array()))
                doFinal(data)
            }
    }
}
