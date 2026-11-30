package com.max1874.dou

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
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
    var topics by mutableStateOf(emptyList<Topic>())
        private set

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
    /** The task this phone sent last, which the conversation follows to the bottom. */
    var sent by mutableStateOf<Int?>(null)
        private set

    /** What was pasted or dropped into the composer and not sent yet, kept here so turning the phone keeps it. */
    val attachments = mutableStateListOf<Attachment>()
    private var loop: Job? = null
    /**
     * Where the next history page starts (null: the latest), whether the service has nothing older, and whether a page is on
     * its way. The cursor follows the history pages themselves: the snapshot keeps each 频道's recent items, so its earliest
     * item can be far older than conversation the snapshot left out.
     */
    private var older: Long? = null
    private var exhausted = false
    private var loadingOlder = false
    private val editsDuringLoad = mutableMapOf<String, Item>()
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
        topics = emptyList()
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
                            topics = snapshot.topics
                            older = null
                            exhausted = false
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
            is Event.HistoryItem -> applyEdit(event.item)
            is Event.Text -> {
                val index = items.indexOfLast { it.task == event.task }
                if (index >= 0) items[index] = items[index].let { it.copy(text = it.text + event.text) }
            }
            is Event.Jobs -> schedule = event.schedule
            is Event.Topics -> topics = event.topics
            is Event.Removed -> items.removeAll { it.id == event.id }
        }
    }

    private fun applyEdit(item: Item) {
        if (loadingOlder) editsDuringLoad[item.id] = item
        val index = items.indexOfFirst { it.id == item.id }
        if (index >= 0) items[index] = item
    }

    suspend fun createTopic(name: String): Topic {
        val topic = (client ?: throw DouError("还没连上 Dou。")).createTopic(name)
        if (topics.none { it.id == topic.id }) topics = topics + topic
        return topic
    }

    suspend fun send(text: String, topic: String? = null, attachments: List<Attachment> = emptyList()) {
        val last = items.lastOrNull { topic == null || (it.topic == topic && it.kind == Item.Kind.TASK) }
        val after = last?.takeIf { it.kind == Item.Kind.TASK && !it.isActive }?.id.orEmpty()
        sent = (client ?: throw DouError("还没连上 Dou。")).send(text, topic, attachments, after)
    }

    /**
     * Loads the next 30 older items of the conversation, in every 频道 as the phone shows it, before the earliest one shown.
     */
    suspend fun loadOlder() {
        val client = client ?: return
        if (loadingOlder || exhausted) return
        loadingOlder = true
        try {
            // Pages the snapshot already holds bring nothing new, so they are passed over until one does.
            do {
                val page = client.history(before = older, limit = 30)
                // A reconnect in between replaced the items, and this page may no longer fit them.
                if (client !== this.client) return
                val known = items.mapTo(HashSet()) { it.id }
                val fresh = page.items.filter { it.id !in known }.map { editsDuringLoad[it.id] ?: it }
                if (fresh.isNotEmpty()) {
                    val merged = (fresh + items).sortedBy { it.at }
                    items.clear()
                    items.addAll(merged)
                }
                older = page.items.firstOrNull()?.at ?: older
                exhausted = !page.hasMore || page.items.isEmpty()
            } while (fresh.isEmpty() && !exhausted)
        } catch (error: Exception) {
            // A failed page only leaves the next scroll to try again.
            if (error is CancellationException) throw error
        } finally {
            editsDuringLoad.clear()
            loadingOlder = false
        }
    }

    suspend fun stop(item: Item) {
        val task = item.task ?: return
        (client ?: throw DouError("还没连上 Dou。")).stop(task)
    }

    suspend fun retry(item: Item) {
        val task = item.task ?: return
        sent = (client ?: throw DouError("还没连上 Dou。")).retry(task)
    }

    suspend fun undo(item: Item) {
        val task = item.task ?: return
        val current = client ?: throw DouError("还没连上 Dou。")
        val updated = current.undo(task)
        if (updated != null && current === client) applyEdit(updated)
    }

    /** The result arrives as a schedule event and, for a change, a notice in the conversation. */
    suspend fun act(job: Schedule.Job, action: JobAction) = (client ?: throw DouError("还没连上 Dou。")).job(job.key, action)
}
