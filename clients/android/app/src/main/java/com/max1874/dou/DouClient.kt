package com.max1874.dou

import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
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

    suspend fun schedule() = Schedule.from(transport.call("GET", "/v1/schedule"))

    /** A whole note, by its workspace-relative path. */
    suspend fun note(path: String): String =
        transport.call("GET", "/v1/note?path=" + URLEncoder.encode(path, "UTF-8")).getString("text")

    /** One image attached to a message, decoded from its `data:` URL into JPEG bytes. */
    suspend fun image(name: String): ByteArray {
        val url = transport.call("GET", "/v1/image?name=" + URLEncoder.encode(name, "UTF-8")).getString("url")
        val comma = url.indexOf(',')
        if (comma < 0) throw DouError("这张图打不开。")
        return Base64.decode(url.substring(comma + 1), Base64.DEFAULT)
    }

    /** Sends a message; it becomes a task, whose progress arrives as events. */
    suspend fun send(text: String, topic: String? = null) {
        transport.call("POST", "/v1/messages", JSONObject().put("text", text).apply { if (topic != null) put("topic", topic) })
    }

    suspend fun stop(task: Int) = transport.call("POST", "/v1/tasks/$task/stop").getBoolean("ok")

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
            "text" -> Event.Text(data.getInt("task"), data.getString("text"))
            "schedule" -> Event.Jobs(Schedule.from(data))
            "remove" -> Event.Removed(data.getString("id"))
            else -> null
        }
    }

    companion object {
        /** Reaches Dou: straight to the home address when it answers within 2 s or there is no relay, otherwise through the relay. */
        suspend fun connect(account: Account): DouClient {
            val home = account.address?.let { Direct(it, account.token) }
            val relay = account.relay ?: return DouClient(home ?: throw DouError("没有 Dou 的地址。"))
            return DouClient(if (home?.answers() == true) home else RelayChannel.open(relay, account.token))
        }
    }
}

/** Plain HTTP to Dou's address on the home network, with the token as a bearer header. */
private class Direct(private val address: String, private val token: String) : Transport {
    /** Whether the service answers at all within 2 s, whatever it says. */
    suspend fun answers() = withContext(Dispatchers.IO) {
        val connection = open("GET", "/v1/schedule").apply {
            connectTimeout = 2_000
            readTimeout = 2_000
        }
        try {
            runCatching { connection.responseCode }.isSuccess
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
