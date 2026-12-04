package com.max1874.dou

import java.time.LocalDate

/** How often a job comes, which is how the timetable groups them (`DESIGN.md`, "划线"). */
enum class Cadence(val title: String) { DAILY("每天"), WEEKLY("每周"), MONTHLY("每月"), YEARLY("每年"), DATED("到日子") }

/**
 * A job's place in the timetable, read from its time as written ("每月 5 日 08:00", "2027-02-01 起每天 08:00"). [day] goes
 * with the hour ("周三", "5 日", "12 月 1 日") and is empty for a job that comes every day.
 */
data class Slot(val job: Schedule.Job, val cadence: Cadence, val day: String, val hour: String, val order: String)

/** The job in one line: its name, or without one its text as prose. */
val Schedule.Job.title get() = name ?: plainLine(shown.text)

/** Whether the job sends its text as a reminder, rather than giving it to Dou to do. */
val Schedule.Job.sends get() = action != "做"

val Schedule.Job.slot: Slot
    get() {
        val parts = time.split(' ').filter { it.isNotEmpty() }
        val hour = parts.lastOrNull { ':' in it }.orEmpty()
        val rule = parts.filter { it != hour }.joinToString("")
        val rest = rule.drop(2)
        val monthDay = rest.takeWhile { it.isDigit() }
        // Jobs on a date come in the order of their next day; one that will not come again goes last.
        val byNext = "%013d".format(next ?: 9_999_999_999_999)
        return when {
            rule == "每天" -> Slot(this, Cadence.DAILY, "", hour, hour)
            rule.startsWith("每周") -> {
                val weekday = "一二三四五六日天".indexOf(rest.firstOrNull() ?: '一').coerceIn(0, 6)
                Slot(this, Cadence.WEEKLY, "周$rest", hour, "$weekday$hour")
            }
            rule.startsWith("每月") && monthDay.isNotEmpty() -> Slot(this, Cadence.MONTHLY, "${monthDay.toInt()} 日", hour, "%02d".format(monthDay.toInt()) + hour)
            rule.startsWith("每年") -> Slot(this, Cadence.YEARLY, rest, hour, byNext)
            else -> {
                val day = next?.zoned()?.let { "${it.monthValue} 月 ${it.dayOfMonth} 日" + if ("起" in rule) "起" else "" }
                Slot(this, Cadence.DATED, day ?: rule, hour, byNext)
            }
        }
    }

/** The jobs under how often they come, each group in the order its jobs come round. */
val Schedule.timetable: List<Pair<Cadence, List<Slot>>>
    get() = jobs.map { it.slot }.groupBy { it.cadence }.toSortedMap().map { (cadence, slots) -> cadence to slots.sortedBy { it.order } }

/** What still comes today, soonest first. */
val Schedule.today: List<Schedule.Job>
    get() = jobs.filter { !it.paused && it.next?.zoned()?.toLocalDate() == LocalDate.now() }.sortedBy { it.next }
