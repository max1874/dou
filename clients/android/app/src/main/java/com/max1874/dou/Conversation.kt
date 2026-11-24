package com.max1874.dou

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.produceIn
import kotlinx.coroutines.launch

/**
 * Dou's one conversation as the app shows it: the snapshot, kept current by the event stream, reconnecting when it drops.
 * State changes only on the main thread, where viewModelScope runs.
 */
class Conversation(private val accounts: AccountStore) : ViewModel() {
    sealed interface Connection {
        data object Connecting : Connection
        data object Online : Connection

        /** Why the last attempt failed; another follows on its own, unless the pairing was refused ([unpaired]). */
        data class Offline(val reason: String, val unpaired: Boolean = false) : Connection
    }

    /** Oldest first, as the service sends them. */
    val items = mutableStateListOf<Item>()

    /** The scheduled jobs, read on connecting and kept current by the stream. */
    var schedule by mutableStateOf<Schedule?>(null)
        private set

    /** Whether Dou's Feishu entrance is on, as of the last snapshot. */
    var feishu by mutableStateOf(false)
        private set
    var connection by mutableStateOf<Connection>(Connection.Connecting)
        private set
    var account by mutableStateOf(accounts.saved())
        private set
    /** The connection's client while it is up. */
    var client by mutableStateOf<DouClient?>(null)
        private set
    private var loop: Job? = null
    private val imageCache = LinkedHashMap<String, ByteArray>(32, 0.75f, true)

    /** Fetches an image attached to a message once and caches its bytes in memory. */
    suspend fun imageBytes(name: String): ByteArray? {
        imageCache[name]?.let { return it }
        val bytes = runCatching { client?.image(name) }.getOrNull() ?: return null
        if (imageCache.size >= 64) imageCache.remove(imageCache.keys.first())
        imageCache[name] = bytes
        return bytes
    }

    /** The task Dou is working on in the conversation now. */
    val current get() = items.lastOrNull { it.isInConversation }

    /** Tasks sent to the background, newest first: the ones the conversation no longer shows working. */
    val tasks get() = items.filter { it.background }.asReversed()

    /** Saves an account that answered and connects to it. */
    fun use(account: Account) {
        accounts.save(account)
        this.account = account
        retry()
    }

    fun forget() {
        accounts.forget()
        pause()
        account = null
        items.clear()
        schedule = null
        connection = Connection.Connecting
    }

    /** Connects now, skipping whatever wait the last failure started. */
    fun retry() {
        pause()
        resume()
    }

    /** Listens while the app is on screen; [pause] stops, so a phone in a pocket keeps no stream open. */
    fun resume() {
        val account = account ?: return
        if (loop != null) return
        connection = Connection.Connecting
        loop = viewModelScope.launch {
            var wait = 1_000L
            while (true) {
                try {
                    // Each attempt chooses the way in again: home when it answers, the relay otherwise.
                    DouClient.connect(account).use { client ->
                        coroutineScope {
                            // The stream opens before the snapshot is read, so nothing that happens in between is lost.
                            val events = client.events().produceIn(this)
                            val snapshot = client.snapshot()
                            schedule = client.schedule()
                            items.clear()
                            items.addAll(snapshot.items)
                            feishu = snapshot.feishu
                            this@Conversation.client = client
                            connection = Connection.Online
                            wait = 1_000L
                            for (event in events) apply(event)
                        }
                    }
                    connection = Connection.Offline("连接断了。")
                } catch (error: Exception) {
                    // A cancelled loop stops here; any other failure, even one shaped as a cancellation, waits and retries.
                    ensureActive()
                    val unpaired = error is DouError && error.unpaired
                    connection = Connection.Offline(error.reason(), unpaired)
                    // A refused pairing stays refused: stop, and let the status line lead to pairing again.
                    if (unpaired) {
                        client = null
                        loop = null
                        return@launch
                    }
                }
                client = null
                delay(wait)
                wait = (wait * 2).coerceAtMost(30_000L)
            }
        }
    }

    fun pause() {
        loop?.cancel()
        loop = null
        client = null
    }

    private fun apply(event: Event) {
        when (event) {
            is Event.Changed -> {
                val index = items.indexOfFirst { it.id == event.item.id }
                if (index >= 0) items[index] = event.item else items.add(event.item)
            }
            is Event.Text -> {
                val index = items.indexOfLast { it.task == event.task }
                if (index >= 0) items[index] = items[index].let { it.copy(text = it.text + event.text) }
            }
            is Event.Jobs -> schedule = event.schedule
            is Event.Removed -> items.removeAll { it.id == event.id }
        }
    }

    suspend fun send(text: String, topic: String? = null) = (client ?: throw DouError("还没连上 Dou。")).send(text, topic)

    suspend fun stop(item: Item) {
        val task = item.task ?: return
        client?.stop(task)
    }

    /** The card updates from the item event that follows. */
    suspend fun undo(item: Item) {
        val task = item.task ?: return
        client?.undo(task)
    }

    /** The result arrives as a schedule event and, for a change, a notice in the conversation. */
    suspend fun act(job: Schedule.Job, action: JobAction) = (client ?: throw DouError("还没连上 Dou。")).job(job.key, action)
}
