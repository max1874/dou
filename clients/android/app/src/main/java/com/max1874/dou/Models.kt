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
    /** Whether [text] is exact tool output, such as a mail draft, to show as written rather than as Markdown. */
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
    /** Why it stopped unfinished, apart from what it had written; null from a core that put the reason in [text]. */
    val failure: String? = null,
    /** How long the last attempt took, in milliseconds. */
    val took: Double?,
    /** Image filenames stored on the service; quoted images lead the list. */
    val images: List<String> = emptyList(),
    /** The files sent with the message. */
    val files: List<SentFile> = emptyList(),
    private val sentWords: String? = null,
    /** What Dou asked Max while it ran in the background, and what he answered. */
    val thread: List<ThreadEntry> = emptyList(),
    /** When it ended, in milliseconds since the epoch; older tasks have only [took]. */
    val endedAt: Long? = null,
) {
    enum class Kind { TASK, NOTICE }
    enum class Entrance { APP, FEISHU, TERMINAL, SCHEDULE, UNKNOWN }
    enum class Status(val label: String) {
        QUEUED("排队中"), RUNNING("进行中"), DONE("已完成"), STOPPED("已停止"), UNFINISHED("未完成")
    }

    /** Images attached directly to this message (excluding images carried by a quoted Feishu message). */
    val ownImages: List<String> get() = images.drop((quote?.images ?: 0).coerceAtMost(images.size))

    /** What Max said: the service sends `words` only when the prompt is its stand-in for attachments ("（发了 2 张图）"). */
    val words get() = sentWords ?: prompt

    /** A scheduled task's instruction, without its "定时任务到点了（…）：" wrapper. */
    val scheduleInstruction get() = if (entrance == Entrance.SCHEDULE) prompt.substringAfter('：').trim() else prompt
    // Run by hand; before 2026-12-04 such a run was called 试跑.
    val isScheduledTest get() = entrance == Entrance.SCHEDULE && (prompt.startsWith("定时任务手动运行") || prompt.startsWith("定时任务试跑"))

    /** The task Dou is working on in the conversation now; the composer can stop it or send it to the background. */
    val isInConversation get() = status == Status.RUNNING && !background
    val isActive get() = status == Status.RUNNING || status == Status.QUEUED

    /** Gone to the background: from here on it is a thread, and what it says comes later in the conversation. */
    val threaded get() = background && task != null

    /** The question Dou is waiting on Max to answer, if he is. */
    val asking get() = thread.lastOrNull()?.takeIf { status == Status.RUNNING && it.fromDou }

    /** When a background task ended, so its outcome takes its place in the conversation then. */
    val ended get() = if (background && !isActive) endedAt ?: (at + (took ?: 0.0).toLong()) else null

    /** Only a finished reply can be copied: a stopped or unfinished one is not the answer. */
    val copyable get() = status == Status.DONE && text.isNotEmpty()

    /** The item as the service sends it, which [from] reads back. */
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("task", task ?: JSONObject.NULL).put("kind", kind.name.lowercase())
        .put("entrance", entrance.name.lowercase()).put("topic", topic ?: JSONObject.NULL).put("at", at).put("prompt", prompt)
        .put("status", status.label).put("text", text).put("verbatim", verbatim)
        .put("steps", JSONArray(steps.map { JSONObject().put("name", it.name).put("subject", it.subject) }))
        .put("citations", JSONArray(citations.map {
            JSONObject().put("path", it.path).put("line", it.line).put("quote", it.quote).put("source", it.source ?: "")
        }))
        .put("links", JSONArray(links.map { JSONObject().put("url", it.url).put("title", it.title) }))
        .put("quote", quote?.let { JSONObject().put("from", if (it.fromDou) "dou" else "self").put("text", it.text).put("images", it.images) })
        .put("changes", JSONArray(changes)).put("commit", commit).put("background", background).put("events", JSONArray(events))
        .put("undoable", undoable).put("retryable", retryable).put("failure", failure ?: JSONObject.NULL)
        .put("took", took ?: JSONObject.NULL).put("images", JSONArray(images))
        .put("files", JSONArray(files.map { JSONObject().put("name", it.name).put("size", it.size) }))
        .put("words", sentWords).put("endedAt", endedAt ?: JSONObject.NULL)
        .put("thread", JSONArray(thread.map {
            JSONObject().put("at", it.at).put("from", if (it.fromDou) "dou" else "max").put("text", it.text).put("after", it.after)
        }))

    companion object {
        fun from(json: JSONObject) = Item(
            id = json.getString("id"),
            task = if (json.isNull("task")) null else json.getInt("task"),
            kind = named(json.getString("kind")),
            // Null for exchanges remembered before they recorded their entrance.
            entrance = if (json.isNull("entrance")) Entrance.UNKNOWN else named(json.getString("entrance")),
            topic = if (json.isNull("topic")) null else json.optString("topic").ifEmpty { null },
            at = json.getLong("at"),
            prompt = json.getString("prompt"),
            status = json.getString("status").let { label ->
                Status.entries.firstOrNull { it.label == label } ?: throw JSONException("unknown status $label")
            },
            text = json.getString("text"),
            verbatim = json.getBoolean("verbatim"),
            steps = json.getJSONArray("steps").objects { Step(it.getString("name"), it.getString("subject")) },
            citations = json.getJSONArray("citations").objects {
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
            failure = if (json.isNull("failure")) null else json.optString("failure").ifEmpty { null },
            took = if (json.isNull("took")) null else json.getDouble("took"),
            images = json.optJSONArray("images")?.strings() ?: emptyList(),
            files = json.optJSONArray("files")?.objects { SentFile(it.getString("name"), it.getLong("size")) } ?: emptyList(),
            sentWords = json.opt("words") as? String,
            thread = json.optJSONArray("thread")?.objects {
                ThreadEntry(it.getLong("at"), it.getString("from") == "dou", it.getString("text"), it.getInt("after"))
            } ?: emptyList(),
            endedAt = if (json.isNull("endedAt")) null else json.optLong("endedAt"),
        )
    }
}

data class SentFile(val name: String, val size: Long)

/** One thing said about a background task: Dou asking, Max answering, each after [after] of its steps. */
data class ThreadEntry(val at: Long, val fromDou: Boolean, val text: String, val after: Int)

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
    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name)

    companion object {
        fun from(json: JSONObject) = Topic(json.getString("id"), json.getString("name"))
    }
}

data class MailAccount(val alias: String, val email: String, val authorized: Boolean)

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
        /** The job as Max reads it, worded by the Core. */
        val shown: Shown,
        val next: Long?,
        val fired: Long?,
        /** The latest runs, oldest first. */
        val runs: List<Run>,
    )

    data class Shown(
        /** "2024 年 3 月 16 日起每 100 天 00:00", "12 月 4 日 周五 22:00"; a time written in words already, as written. */
        val time: String,
        /** The text as the next message will say it: "已经 1000 天" where the note has "已经 {天数} 天". */
        val text: String,
    )

    data class Run(
        val at: Long,
        /** When it was due; earlier than [at] means it ran late. */
        val due: Long,
        /** A test run asked for from an app. */
        val test: Boolean,
    )

    /** The jobs as the service sends them, which [from] reads back. */
    fun toJson(): JSONObject = JSONObject().put("sends", sends).put("errors", JSONArray(errors)).put("jobs", JSONArray(jobs.map {
        JSONObject().put("key", it.key).put("line", it.line).put("when", it.time).put("action", it.action)
            .put("name", it.name ?: JSONObject.NULL).put("text", it.text).put("paused", it.paused)
            .put("shown", JSONObject().put("when", it.shown.time).put("text", it.shown.text))
            .put("next", it.next ?: JSONObject.NULL).put("fired", it.fired ?: JSONObject.NULL)
            .put("runs", JSONArray(it.runs.map { run -> JSONObject().put("at", run.at).put("due", run.due).put("test", run.test) }))
    }))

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
                    shown = it.getJSONObject("shown").let { shown -> Shown(shown.getString("when"), shown.getString("text")) },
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
