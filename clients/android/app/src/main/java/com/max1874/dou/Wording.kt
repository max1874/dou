package com.max1874.dou

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToLong

/** Where a message came from, named in the time line above it when it was not an app. */
val Item.Entrance.place: String?
    get() = when (this) {
        Item.Entrance.FEISHU -> "飞书"
        Item.Entrance.TERMINAL -> "终端"
        Item.Entrance.APP, Item.Entrance.SCHEDULE, Item.Entrance.UNKNOWN -> null
    }

private val verbs = mapOf(
    "read" to "读",
    "locate" to "找笔记",
    "find" to "找笔记",
    "grep" to "搜笔记",
    "cite" to "引用",
    "write" to "写",
    "edit" to "改",
    "recall" to "回想",
    "skill" to "技能",
    "exec" to "运行",
    "delegate" to "委派",
    "stop" to "停止",
    "answer" to "转告",
    "搜索" to "搜网页",
    "打开" to "看网页",
    "查找" to "在网页里找",
)

/** The mail plugin's tools, named `mail.<action>`. */
private val mailVerbs = mapOf(
    "accounts" to "看邮箱",
    "drafts" to "看草稿",
    "list" to "看邮件",
    "search" to "搜邮件",
    "read" to "读邮件",
    "draft-reply" to "起草回复",
    "draft-new" to "起草邮件",
    "update-draft" to "改草稿",
    "send-draft" to "发邮件",
)

val Step.verb get() = verbs[name] ?: if (name.startsWith("mail.")) mailVerbs[name.removePrefix("mail.")] ?: "查邮件" else "用插件"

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

private val noteTools = setOf("read", "locate", "find", "grep", "cite", "write", "edit")

/** What the steps did, as "查了 2 处笔记 · 查了 1 次邮件 · 搜了 1 次网页"; only the note tools count as notes. */
val Item.stepCounts: String
    get() {
        val mail = steps.count { it.name.startsWith("mail.") }
        return listOf(
            steps.count { it.name in noteTools } to "查了 %d 处笔记",
            steps.count { it.name == "recall" } to "回想了 %d 次",
            mail to "查了 %d 次邮件",
            steps.count { '.' in it.name } - mail to "用了 %d 次插件",
            steps.count { it.name == "skill" } to "读了 %d 个技能",
            steps.count { it.name == "exec" } to "运行了 %d 次命令",
            steps.count { it.name == "delegate" } to "委派了 %d 次",
            steps.count { it.name == "搜索" } to "搜了 %d 次网页",
            steps.count { it.name == "打开" } to "看了 %d 个网页",
        ).filter { it.first > 0 }.joinToString(" · ") { (count, words) -> words.format(count) }
    }

/** The notes to list under an answer: a schedule change is already told by its events. */
val Item.listedChanges get() = if (events.isEmpty()) changes else changes.filter { it != "定时任务.md" }

/** The fold above a reply: "查了 3 处笔记 · 13.7 秒". */
val Item.stepsLine get() = stepCounts + (took?.let { " · %.1f 秒".format(Locale.ROOT, it / 1000) } ?: "")

/** Where a quoted line comes from, as the conversation says it: "来自你的笔记 · 投资 · 第 12 行". */
val Citation.source get() = "来自你的笔记 · ${path.noteName} · 第 $line 行"

val String.fileName get() = substringAfterLast('/')

/** A note as citations name it: "投资", not "Money/投资.md". */
val String.noteName get() = fileName.substringBeforeLast('.')

/** The folder a note sits in, empty at the top of `~/AI`. */
val String.folder get() = substringBeforeLast('/', "")

/** The note that holds the scheduled jobs (src/schedule.ts). */
const val SCHEDULE_NOTE = "定时任务.md"


/** How one run went: "已发送", "已运行" or "手动运行", noting a late one. */
fun Schedule.Run.outcome(sends: Boolean): String {
    if (test) return "手动运行"
    val late = ((at - due) / 60_000.0).roundToLong()
    // Late from 5 minutes on, as the service and the other apps count it.
    return (if (sends) "已发送" else "已运行") + if (late >= 5) "（晚了 $late 分钟）" else ""
}

/** The next day, without the hour the rule already says: "12 月 11 日 周五" under "每 100 天 00:00". */
fun Long.nextDay(rule: String): String {
    val full = dayWeekdayTime()
    val clock = " " + Instant.ofEpochMilli(this).atZone(beijing).format(time)
    return if (rule.endsWith(clock.trim()) && full.endsWith(clock)) full.removeSuffix(clock) else full
}

private fun formatter(pattern: String) = DateTimeFormatter.ofPattern(pattern, Locale.CHINA)
private val time = formatter("HH:mm")
private val dayTime = formatter("M 月 d 日 HH:mm")
private val dayWeekdayTime = formatter("M 月 d 日 EEE HH:mm")

fun Long.zoned() = Instant.ofEpochMilli(this).atZone(ZoneId.systemDefault())

/** "14:31": the day stands in the conversation's heading above. */
fun Long.clock(): String = zoned().format(time)

private val beijing = ZoneId.of("Asia/Shanghai")

/** The Beijing day a moment falls on, as src/memory.ts counts days. */
fun Long.beijingDay(): LocalDate = Instant.ofEpochMilli(this).atZone(beijing).toLocalDate()

fun beijingToday(): LocalDate = LocalDate.now(beijing)

/** A file's size as the Apple apps say it (`ByteCountFormatter`, decimal): "820 字节", "48 KB", "2.4 MB". */
val Long.sizeText: String
    get() = when {
        this < 1_000 -> "$this 字节"
        this < 1_000_000 -> "${(this + 500) / 1_000} KB"
        else -> "%.1f MB".format(Locale.ROOT, this / 1_000_000.0)
    }

/**
 * A day as the conversation heads it: 今天 or 昨天 with the date after it, an earlier day by its date with the weekday
 * after it.
 */
fun LocalDate.heading(): Pair<String, String> {
    val date = "$monthValue 月 $dayOfMonth 日"
    val weekday = "周" + "一二三四五六日"[dayOfWeek.value - 1]
    val today = beijingToday()
    return when (this) {
        today -> "今天" to "$date $weekday"
        today.minusDays(1) -> "昨天" to "$date $weekday"
        else -> date to weekday
    }
}

/** The time today, otherwise the day and time. */
fun Long.short(): String = zoned().let { if (it.toLocalDate() == LocalDate.now()) it.format(time) else it.format(dayTime) }

fun Long.dayTime(): String = zoned().format(dayTime)

fun Long.dayWeekdayTime(): String {
    val next = Instant.ofEpochMilli(this).atZone(beijing)
    val year = if (next.year == beijingToday().year) "" else "${next.year} 年 "
    return year + next.format(dayWeekdayTime)
}

