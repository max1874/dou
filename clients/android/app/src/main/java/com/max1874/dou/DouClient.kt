package com.max1874.dou

import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.Closeable
import java.io.IOException
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.net.UnknownHostException

/** One way of carrying the app interface's requests: straight to the home address, or through the relay. */
interface Transport : Closeable {
    /** A request's JSON answer, or a DouError when the status is not 200. [path] starts with `/` and may carry a query. */
    suspend fun call(method: String, path: String, body: JSONObject? = null): JSONObject

    /** The event stream as event names and their JSON data. */
    fun events(): Flow<Pair<String, JSONObject>>

    override fun close() {}
}

/** The service's app interface (docs/apps.md), one call per route, whichever way it travels. Closing it ends the connection. */
class DouClient private constructor(private val transport: Transport) : Closeable by transport {
    /** Whether the calls go through the relay rather than straight to the home address. */
    val relayed get() = transport is RelayChannel

    suspend fun snapshot() = Snapshot.from(transport.call("GET", "/v1/snapshot"))

    /**
     * A page of the whole conversation, archived days included, oldest first: the [limit] items before [before], or the
     * latest; only those that match [query] when there is one.
     */
    suspend fun history(before: Long?, limit: Int, topic: String? = null, query: String? = null) =
        HistoryPage.from(transport.call("GET", "/v1/history?limit=$limit" + (before?.let { "&before=$it" } ?: "") +
            (topic?.let { "&topic=" + URLEncoder.encode(it, "UTF-8") } ?: "") +
            (query?.let { "&q=" + URLEncoder.encode(it, "UTF-8") } ?: "")))

    suspend fun createTopic(name: String): Topic {
        val body = JSONObject().put("name", name).put("icon", "envelope").put("instructions", "")
        return Topic.from(transport.call("POST", "/v1/topics", body).getJSONObject("topic"))
    }

    suspend fun mailAccounts() = transport.call("GET", "/v1/plugins/mail/accounts").getJSONArray("accounts").objects {
        MailAccount(it.getString("alias"), it.getString("email"), it.getBoolean("authorized"))
    }

    suspend fun schedule() = Schedule.from(transport.call("GET", "/v1/schedule"))

    /** A whole note, by its workspace-relative path; a citation's `source` lets the service find it after a rename. */
    suspend fun note(reference: NoteReference): JSONObject {
        fun encode(value: String) = URLEncoder.encode(value, "UTF-8")
        return transport.call("GET", "/v1/note?path=" + encode(reference.path) + reference.source?.let { "&source=" + encode(it) }.orEmpty())
    }

    /** One image attached to a message, decoded from its `data:` URL into JPEG bytes. */
    suspend fun image(name: String): ByteArray {
        val url = transport.call("GET", "/v1/image?name=" + URLEncoder.encode(name, "UTF-8")).getString("url")
        val comma = url.indexOf(',')
        if (comma < 0) throw DouError("这张图打不开。")
        return Base64.decode(url.substring(comma + 1), Base64.DEFAULT)
    }

    /**
     * Sends a message with what was pasted or dropped beside it, pictures in `images` and anything else in `files`; it
     * becomes the task returned, whose progress arrives as events.
     */
    suspend fun send(text: String, topic: String? = null, attachments: List<Attachment> = emptyList()): Int =
        // Off the main thread: several megabytes of base64 are built, and the relay encrypts them before sending.
        withContext(Dispatchers.Default) {
            fun base64(data: ByteArray) = Base64.encodeToString(data, Base64.NO_WRAP)
            val (pictures, files) = attachments.partition { it.preview != null }
            val body = JSONObject().put("text", text).apply {
                if (topic != null) put("topic", topic)
                if (pictures.isNotEmpty()) put("images", JSONArray(pictures.map { base64(it.data) }))
                if (files.isNotEmpty()) put("files", JSONArray(files.map { JSONObject().put("name", it.name).put("data", base64(it.data)) }))
            }
            transport.call("POST", "/v1/messages", body).getInt("task")
        }

    suspend fun stop(task: Int) = transport.call("POST", "/v1/tasks/$task/stop").getBoolean("ok")

    /** False when the task no longer waits for an answer. */
    suspend fun answer(task: Int, text: String) = transport.call("POST", "/v1/tasks/$task/answer", JSONObject().put("text", text)).getBoolean("ok")

    suspend fun retry(task: Int) = transport.call("POST", "/v1/tasks/$task/retry").getInt("task")

    /** Reverts the task's commit with a new one. */
    suspend fun undo(task: Int) {
        transport.call("POST", "/v1/tasks/$task/undo")
    }

    /** The result arrives as a schedule event and, for a change, a notice in the conversation. */
    suspend fun job(key: String, action: JobAction) {
        transport.call("POST", "/v1/jobs/$key/${action.route}")
    }

    /** The conversation's changes as they happen, until the connection drops. */
    fun events(): Flow<Event> = transport.events().mapNotNull { (type, data) ->
        when (type) {
            "item" -> Event.Changed(Item.from(data))
            "history-item" -> Event.HistoryItem(Item.from(data))
            "text" -> Event.Text(data.getInt("task"), data.getString("text"))
            "schedule" -> Event.Jobs(Schedule.from(data))
            "topics" -> Event.Topics(data.getJSONArray("topics").objects(Topic::from))
            "remove" -> Event.Removed(data.getString("id"))
            else -> null
        }
    }

    companion object {
        /** Whether [account] reaches a Dou that answers, before it is saved: a DouError or a network failure if not. */
        suspend fun verify(account: Account) {
            connect(account).use { it.snapshot() }
        }

        /** Reaches Dou: straight to the home address when it answers within 2 s or there is no relay, otherwise through the relay. */
        suspend fun connect(account: Account): DouClient = coroutineScope {
            val home = account.address?.let { Direct(it, account.token) }
            val relay = account.relay ?: return@coroutineScope DouClient(home ?: throw DouError("没有 Dou 的地址。"))
            if (home == null) return@coroutineScope DouClient(RelayChannel.open(relay, account.token))
            // The relay is opened while home is asked, so away from home the 2 s it takes to give up on home are not added to
            // the relay's own few seconds; at home the relay channel, opened or still opening, is closed again.
            val away = async { RelayChannel.open(relay, account.token) }
            if (home.answers()) {
                away.cancel()
                runCatching { away.await() }.getOrNull()?.close()
                DouClient(home)
            } else {
                DouClient(away.await())
            }
        }
    }
}

/** Plain HTTP to Dou's address on the home network, with the token as a bearer header. */
private class Direct(private val address: String, private val token: String) : Transport {
    /**
     * Whether this Dou accepts the token here within 2 s. Anything else, even a 401 from whatever now has the old home
     * address, goes through the relay, where only this Dou's own refusal counts as unpaired.
     */
    suspend fun answers() = withContext(Dispatchers.IO) {
        val connection = open("GET", "/v1/schedule").apply {
            connectTimeout = 2_000
            readTimeout = 2_000
        }
        try {
            runCatching { connection.responseCode }.getOrNull() == 200
        } finally {
            connection.disconnect()
        }
    }

    override suspend fun call(method: String, path: String, body: JSONObject?): JSONObject = withContext(Dispatchers.IO) {
        val connection = open(method, path)
        try {
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(body.toString().toByteArray()) }
            }
            val status = connection.responseCode
            if (status != 200) throw failure(connection, status)
            JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
        } finally {
            connection.disconnect()
        }
    }

    /**
     * Server-Sent Events, each with one `data:` line, so an event is complete when its data arrives. Lines are read on a
     * thread of their own; cancelling the flow closes the connection, which is what frees that thread.
     */
    override fun events(): Flow<Pair<String, JSONObject>> = callbackFlow {
        val connection = open("GET", "/v1/events")
        launch(Dispatchers.IO) {
            try {
                val status = connection.responseCode
                if (status != 200) throw failure(connection, status)
                connection.inputStream.bufferedReader().use { reader ->
                    var type = ""
                    while (true) {
                        val line = reader.readLine() ?: break
                        if (line.startsWith("event: ")) {
                            type = line.removePrefix("event: ")
                        } else if (line.startsWith("data: ")) {
                            send(type to JSONObject(line.removePrefix("data: ")))
                            type = ""
                        }
                    }
                }
                close()
            } catch (error: Exception) {
                close(error)
            }
        }
        awaitClose { connection.disconnect() }
    }

    private fun open(method: String, path: String) =
        (URL(address + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 10_000
            // The event stream carries a comment every 25 s, so a longer silence is a connection that died quietly.
            readTimeout = 90_000
            useCaches = false
            setRequestProperty("Authorization", "Bearer $token")
        }

    private fun failure(connection: HttpURLConnection, status: Int) =
        refusal(status, runCatching { JSONObject(connection.errorStream.bufferedReader().use { it.readText() }) }.getOrNull())
}

/** A refused request, worded from its status and the service's `error`. */
fun refusal(status: Int, body: JSONObject?) = when {
    status == 401 -> DouError("这台设备的配对失效了，到主 Mac 上重新配对。", unpaired = true)
    status >= 500 -> DouError("Dou 那边出错了，过会儿再试。")
    // The service words its refusals in Chinese; a bare status code would mean nothing to Max.
    else -> DouError(body?.optString("error")?.takeIf { it.isNotEmpty() } ?: "Dou 没能做到这件事。")
}

/**
 * Whether Android lets the app reach the home network, where Dou is: from Android 17 an app targeting it needs
 * ACCESS_LOCAL_NETWORK, which MainActivity asks for and records here. Without it a connection to a home address only
 * times out (developer.android.com/privacy-and-security/local-network-permission), so failures are worded from this.
 */
object LocalNetwork {
    @Volatile var allowed = true
}

/** Why a call failed, in words for Max; the system's own messages are English and name sockets. */
fun Throwable.reason(): String = when (this) {
    is DouError -> message.orEmpty()
    is IOException if !LocalNetwork.allowed && this !is UnknownHostException ->
        "Dou 在家里网络上，要有「附近的设备」权限才连得到：在系统设置 › 应用 › Dou › 权限里打开。"
    is SocketTimeoutException -> "等 Dou 回应超时了。"
    is UnknownHostException -> "找不到这个地址。"
    is ConnectException, is NoRouteToHostException -> "这个地址连不上。"
    is JSONException -> "Dou 回的内容看不懂。"
    is IOException -> "网络断了。"
    else -> "出了点问题，没能做到。"
}
