package com.max1874.dou

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.net.UnknownHostException

/** The service's app interface (docs/apps.md), one call per route. */
class DouClient(private val account: Account) {
    suspend fun snapshot() = Snapshot.from(call("GET", "v1/snapshot"))

    suspend fun schedule() = Schedule.from(call("GET", "v1/schedule"))

    /** A whole note, by its workspace-relative path. */
    suspend fun note(path: String): String =
        call("GET", "v1/note?path=" + URLEncoder.encode(path, "UTF-8")).getString("text")

    /** Sends a message. A `/command` answers with its reply; anything else becomes a task, whose progress arrives as events. */
    suspend fun send(text: String): String? =
        call("POST", "v1/messages", JSONObject().put("text", text)).let { if (it.isNull("reply")) null else it.getString("reply") }

    suspend fun stop(task: Int) = call("POST", "v1/tasks/$task/stop").getBoolean("ok")

    /** Moves the task in the conversation to the background; false when the background is full. */
    suspend fun background(task: Int) = call("POST", "v1/tasks/$task/background").getBoolean("ok")

    /** Reverts the task's commit with a new one. */
    suspend fun undo(task: Int) {
        call("POST", "v1/tasks/$task/undo")
    }

    /** The result arrives as a schedule event and, for a change, a notice in the conversation. */
    suspend fun job(key: String, action: JobAction) {
        call("POST", "v1/jobs/$key/${action.route}")
    }

    /**
     * The conversation's changes as they happen, until the connection drops. Each event has one `data:` line, so an event
     * is complete when its data arrives. Lines are read on a thread of their own; cancelling the flow closes the
     * connection, which is what frees that thread.
     */
    fun events(): Flow<Event> = callbackFlow {
        val connection = open("GET", "v1/events")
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
                            val data = JSONObject(line.removePrefix("data: "))
                            when (type) {
                                "item" -> send(Event.Changed(Item.from(data)))
                                "text" -> send(Event.Text(data.getInt("task"), data.getString("text")))
                                "schedule" -> send(Event.Jobs(Schedule.from(data)))
                            }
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

    private suspend fun call(method: String, path: String, body: JSONObject? = null): JSONObject = withContext(Dispatchers.IO) {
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

    private fun open(method: String, path: String) =
        (URL("${account.address}/$path").openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 10_000
            // The event stream carries a comment every 25 s, so a longer silence is a connection that died quietly.
            readTimeout = 90_000
            useCaches = false
            setRequestProperty("Authorization", "Bearer ${account.token}")
        }

    private fun failure(connection: HttpURLConnection, status: Int): DouError {
        if (status == 401) return DouError("Dou 不认这个口令。")
        val reason = runCatching { JSONObject(connection.errorStream.bufferedReader().use { it.readText() }).getString("error") }
        return DouError(reason.getOrNull() ?: "Dou 回了 $status。")
    }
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
    else -> message ?: toString()
}
