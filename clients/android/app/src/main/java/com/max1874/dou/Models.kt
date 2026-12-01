package com.max1874.dou

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** One entry of Dou's conversation: a message Dou works on, or a notice (docs/apps.md). */
data class Item(
    val id: String,
    /** The task number, or null for a notice. */
    val task: Int?,
    val kind: Kind,
    val entrance: Entrance,
    /** The 频道 it was said in, or null for Dou's main thread. */
    val topic: String?,
    /** Milliseconds since the epoch. */
    val at: Long,
    /** What was asked; empty for a notice. */
    val prompt: String,
    val status: Status,
    /** The reply so far, or the reason it did not finish. */
    val text: String,
    /** The full wording the person is asked to review, including literal Markdown characters. */
    val verbatim: Boolean,
    val steps: List<Step>,
    val citations: List<Citation>,
    /** The web pages the answer cites. */
    val links: List<WebLink>,
    /** The message this one replies to, on Feishu. */
    val quote: Quote?,
    /** Notes the task changed, workspace-relative. */
    val changes: List<String>,
    /** What became of the changes in git, as the service words it. */
    val commit: String,
    val background: Boolean,
    /** What the changes did, as event lines, e.g. "已加定时任务 · 每月 5 日 08:00 · …". */
    val events: List<String>,
    /** Whether the changes can still be undone. */
    val undoable: Boolean,
    /** Whether sending the same words again is safe: the core says so only when nothing was changed or sent yet. */
    val retryable: Boolean,
    /** How long the last attempt took, in milliseconds. */
    val took: Double?,
    /** Image filenames stored on the service; quoted images lead the list. */
    val images: List<String> = emptyList(),
    /** The files sent with the message. */
    val files: List<SentFile> = emptyList(),
    private val sentWords: String? = null,
) {
    enum class Kind { TASK, NOTICE }
    enum class Entrance { APP, FEISHU, TERMINAL, SCHEDULE, UNKNOWN }
    enum class Status(val label: String) {
        QUEUED("排队中"), RUNNING("进行中"), DONE("已完成"), STOPPED("已停止"), UNFINISHED("未完成")
    }

    /** Images attached directly to this message (excluding images carried by a quoted Feishu message). */
    val ownImages: List<String> get() = images.drop((quote?.images ?: 0).coerceAtMost(images.size))

    /** On older records, hide the attachment count only when the surviving attachments account for the whole prompt. */
    val words = sentWords ?: if (images.isEmpty() && files.isEmpty()) prompt else {
        val attachments = buildList {
            if (images.isNotEmpty()) add("${images.size} 张图")
            if (files.isNotEmpty()) add("${files.size} 个文件")
        }.joinToString("和 ")
        if (prompt == "（发了 $attachments）") "" else prompt
    }

    /** A scheduled task's instruction, without its "定时任务到点了（…）：" wrapper. */
    val scheduleInstruction get() = if (entrance == Entrance.SCHEDULE) prompt.substringAfter('：').trim() else prompt
    val isScheduledTest get() = entrance == Entrance.SCHEDULE && prompt.startsWith("定时任务试跑")

    /** The task Dou is working on in the conversation now; the composer can stop it or send it to the background. */
    val isInConversation get() = status == Status.RUNNING && !background
    val isActive get() = status == Status.RUNNING || status == Status.QUEUED

    /** Only a finished reply can be copied: a stopped or unfinished one is not the answer. */
    val copyable get() = status == Status.DONE && text.isNotEmpty()

    companion object {
        fun from(json: JSONObject) = Item(
            id = json.getString("id"),
            task = if (json.isNull("task")) null else json.getInt("task"),
            kind = named(json.getString("kind")),
            entrance = if (json.opt("entranceKnown") == false) Entrance.UNKNOWN else named(json.getString("entrance")),
            topic = if (json.isNull("topic")) null else json.optString("topic").ifEmpty { null },
            at = json.getLong("at"),
            prompt = json.getString("prompt"),
            status = json.getString("status").let { label ->
                Status.entries.firstOrNull { it.label == label } ?: throw JSONException("unknown status $label")
            },
            text = json.opt("verbatim") as? String ?: json.getString("text"),
            verbatim = json.opt("verbatim") is String,
            steps = json.getJSONArray("steps").objects { Step(it.getString("name"), it.getString("subject")) },
            citations = (json.optJSONArray("sourceExcerpts") ?: json.getJSONArray("citations")).objects {
                Citation(it.getString("path"), it.getInt("line"), it.getString("quote"), it.optString("source").ifEmpty { null })
            },
            links = json.getJSONArray("links").objects { WebLink(it.getString("url"), it.getString("title")) },
            quote = json.optJSONObject("quote")?.let { Quote(it.getString("from") == "dou", it.getString("text"), it.getInt("images")) },
            changes = json.getJSONArray("changes").strings(),
            commit = json.getString("commit"),
            background = json.getBoolean("background"),
            events = json.getJSONArray("events").strings(),
            undoable = json.getBoolean("undoable"),
            retryable = json.optBoolean("retryable"),
            took = if (json.isNull("took")) null else json.getDouble("took"),
            images = json.optJSONArray("images")?.strings() ?: emptyList(),
            files = json.optJSONArray("files")?.objects { SentFile(it.getString("name"), it.getLong("size")) } ?: emptyList(),
            sentWords = json.opt("words") as? String,
        )
    }
}

data class SentFile(val name: String, val size: Long)

data class Step(val name: String, val subject: String)

data class Citation(val path: String, val line: Int, val quote: String, val source: String? = null)

data class Quote(val fromDou: Boolean, val text: String, val images: Int) {
    /** One line above the message, the way Feishu shows a reply: "回复 Dou：…". */
    val line get() = "回复${if (fromDou) " Dou" else "自己"}：" + (if (images > 0) "[$images 张图] " else "") + stripInlineMarkdown(text)
}

data class WebLink(val url: String, val title: String) {
    /** The site, as "raycast.com". */
    val site get() = runCatching { java.net.URI(url).host }.getOrNull()?.removePrefix("www.") ?: url
}

data class Topic(val id: String, val name: String) {
    companion object {
        fun from(json: JSONObject) = Topic(json.getString("id"), json.getString("name"))
    }
}

data class MailAccount(val alias: String, val email: String, val authorized: Boolean)

data class MailWatch(val subscriptions: List<Subscription>, val messages: List<Message>, val next: String?) {
    data class Subscription(val account: String, val email: String, val active: Boolean, val status: String)
    data class Message(val id: String, val from: String, val subject: String, val at: String)

    companion object {
        fun from(json: JSONObject) = MailWatch(
            json.getJSONArray("subscriptions").objects {
                Subscription(it.getString("account"), it.optString("email"), it.getBoolean("active"), it.optString("status"))
            },
            json.getJSONArray("messages").objects { Message(it.getString("id"), it.getString("from"), it.getString("subject"), it.getString("at")) },
            json.optString("next").takeIf { it.isNotEmpty() },
        )
    }
}

data class Snapshot(val feishu: Boolean, val model: String, val items: List<Item>, val topics: List<Topic>) {
    companion object {
        fun from(json: JSONObject) = Snapshot(
            json.getBoolean("feishu"), json.getString("model"), json.getJSONArray("items").objects(Item::from),
            json.optJSONArray("topics")?.objects(Topic::from).orEmpty(),
        )
    }
}

/** A page of the conversation's history, oldest first; [hasMore] when older items remain before it. */
data class HistoryPage(val items: List<Item>, val hasMore: Boolean) {
    companion object {
        fun from(json: JSONObject) = HistoryPage(json.getJSONArray("items").objects(Item::from), json.getBoolean("hasMore"))
    }
}

data class Schedule(
    /** Whether this Dou sends the jobs (its Feishu entrance is on). */
    val sends: Boolean,
    /** Lines of the note the program cannot read, which will never be sent. */
    val errors: List<String>,
    val jobs: List<Job>,
) {
    data class Job(
        val key: String,
        /** The job's line in 定时任务.md. */
        val line: Int,
        /** The time as written, e.g. "每月 5 日 08:00". */
        val time: String,
        /** "发" sends the text as written; "做" gives it to Dou as a message. */
        val action: String,
        /** What lists call the job, when it has been given a name. */
        val name: String?,
        val text: String,
        val paused: Boolean,
        val next: Long?,
        val fired: Long?,
        /** The latest runs, oldest first. */
        val runs: List<Run>,
    )

    data class Run(
        val at: Long,
        /** When it was due; earlier than [at] means it ran late. */
        val due: Long,
        /** A test run asked for from an app. */
        val test: Boolean,
    )

    companion object {
        fun from(json: JSONObject) = Schedule(
            sends = json.getBoolean("sends"),
            errors = json.getJSONArray("errors").strings(),
            jobs = json.getJSONArray("jobs").objects {
                Job(
                    key = it.getString("key"),
                    line = it.getInt("line"),
                    time = it.getString("when"),
                    action = it.getString("action"),
                    name = if (it.isNull("name")) null else it.getString("name"),
                    text = it.getString("text"),
                    paused = it.getBoolean("paused"),
                    next = if (it.isNull("next")) null else it.getLong("next"),
                    fired = if (it.isNull("fired")) null else it.getLong("fired"),
                    runs = it.getJSONArray("runs").objects { run ->
                        Run(run.getLong("at"), run.getLong("due"), run.optBoolean("test"))
                    },
                )
            },
        )
    }
}

/** What an app can do to one scheduled job. Its time and text change by asking Dou in the conversation. */
enum class JobAction(val route: String) {
    PAUSE("pause"), RESUME("resume"), DELETE("delete"),

    /** Sends it now, marked as a test run. */
    RUN("run"),
}

/** A change in the conversation, as the service streams it. */
sealed interface Event {
    /** One item, whole. */
    data class Changed(val item: Item) : Event

    /** An edit to an archived message, wherever that message is already displayed. */
    data class HistoryItem(val item: Item) : Event

    /** The next piece of a reply being written. */
    data class Text(val task: Int, val text: String) : Event

    /** The scheduled jobs, whole, whenever they may have changed. */
    data class Jobs(val schedule: Schedule) : Event

    data class Topics(val topics: List<Topic>) : Event

    /** An item that is gone, such as a silent check that found nothing to say. */
    data class Removed(val id: String) : Event
}

/** A failure worded for Max, shown as it is. [unpaired]: Dou no longer accepts this phone, so retrying cannot help. */
class DouError(message: String, val unpaired: Boolean = false) : Exception(message)

private inline fun <reified E : Enum<E>> named(name: String): E =
    enumValues<E>().firstOrNull { it.name.equals(name, ignoreCase = true) } ?: throw JSONException("unknown value $name")

internal fun <T> JSONArray.objects(transform: (JSONObject) -> T) = List(length()) { transform(getJSONObject(it)) }

private fun JSONArray.strings() = List(length()) { getString(it) }
