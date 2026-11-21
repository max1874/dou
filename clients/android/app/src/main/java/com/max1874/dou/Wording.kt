package com.max1874.dou

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToLong

/** Where a message came from, captioned above Max's bubble when it was not this app. */
val Item.Entrance.place: String?
    get() = when (this) {
        Item.Entrance.FEISHU -> "飞书"
        Item.Entrance.TERMINAL -> "终端"
        Item.Entrance.APP, Item.Entrance.SCHEDULE -> null
    }

private val verbs = mapOf(
    "read" to "读",
    "locate" to "找文件",
    "find" to "找文件",
    "grep" to "搜",
    "cite" to "引用",
    "write" to "写",
    "edit" to "改",
    "recall" to "回想",
    "skill" to "技能",
    "exec" to "运行",
    "delegate" to "委派",
    "stop" to "停止",
)

val Step.verb get() = verbs[name] ?: name

/** A compact human-readable target: strips URL scheme/www/query and caps overly long paths. */
val Step.displaySubject: String
    get() {
        var text = subject.trim()
        if (text.isEmpty()) return ""
        if (text.startsWith("http://") || text.startsWith("https://")) {
            val uri = runCatching { java.net.URI(text) }.getOrNull()
            val host = uri?.host?.removePrefix("www.")
            if (!host.isNullOrEmpty()) {
                val path = uri.rawPath.orEmpty().trimEnd('/')
                text = if (path.isEmpty() || path == "/") host else "$host$path"
            }
        }
        return if (text.length > 44) text.take(43) + "…" else text
    }

/** The step as a short line, in the words the terminal uses for Dou's tools. */
val Step.label get() = displaySubject.let { if (it.isEmpty()) verb else "$verb $it" }

private val web = setOf("搜索", "打开", "查找")
private val nonNote = setOf("搜索", "打开", "查找", "recall", "skill", "exec", "delegate", "stop")

/** The folded steps line, e.g. "查了 2 处笔记 · 运行了 1 次命令 · 搜了 1 次网页 · 13.7 s". */
val Item.stepsLine get() = listOfNotNull(
    steps.count { it.name !in nonNote }.takeIf { it > 0 }?.let { "查了 $it 处笔记" },
    steps.count { it.name == "recall" }.takeIf { it > 0 }?.let { "回想了 $it 次" },
    steps.count { it.name == "skill" }.takeIf { it > 0 }?.let { "读了 $it 个技能" },
    steps.count { it.name == "exec" }.takeIf { it > 0 }?.let { "运行了 $it 次命令" },
    steps.count { it.name == "delegate" }.takeIf { it > 0 }?.let { "委派了 $it 次" },
    steps.count { it.name == "搜索" }.takeIf { it > 0 }?.let { "搜了 $it 次网页" },
    steps.count { it.name == "打开" }.takeIf { it > 0 }?.let { "看了 $it 个网页" },
).joinToString(" · ") + (took?.let { " · %.1f s".format(Locale.ROOT, it / 1000) } ?: "")

val String.fileName get() = substringAfterLast('/')

/** The folder a note sits in, empty at the top of `~/AI`. */
val String.folder get() = substringBeforeLast('/', "")

/** The note that holds the scheduled jobs (src/schedule.ts). */
const val SCHEDULE_NOTE = "定时任务.md"

val Schedule.Job.actionLine get() = if (action == "做") "做：交给 Dou 当一条消息" else "发：原样发到飞书"

/** One run in the job's history, e.g. "11 月 5 日 08:00 · 已发送", noting a test run or a late one. */
val Schedule.Run.line: String
    get() {
        val late = ((at - due) / 60_000.0).roundToLong()
        return "${at.dayTime()} · " + when {
            test -> "试跑"
            late >= 1 -> "已发送（晚了 $late 分钟）"
            else -> "已发送"
        }
    }

private fun formatter(pattern: String) = DateTimeFormatter.ofPattern(pattern, Locale.CHINA)
private val time = formatter("HH:mm")
private val dayTime = formatter("M 月 d 日 HH:mm")
private val dayWeekdayTime = formatter("M 月 d 日 EEE HH:mm")
private val monthDay = formatter("M/d")

private fun Long.zoned() = Instant.ofEpochMilli(this).atZone(ZoneId.systemDefault())

/** The time today, otherwise the day and time. */
fun Long.short(): String = zoned().let { if (it.toLocalDate() == LocalDate.now()) it.format(time) else it.format(dayTime) }

fun Long.dayTime(): String = zoned().format(dayTime)

fun Long.dayWeekdayTime(): String = zoned().format(dayWeekdayTime)

/** A date in a list, e.g. "12/5". */
fun Long.monthDay(): String = zoned().format(monthDay)
