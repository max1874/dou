package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Figures that line up down a column, as times in a timetable do. */
private const val TABULAR = "tnum"

/**
 * Dou's scheduled jobs as a timetable: what still comes today first, then every job under how often it comes, the hour
 * leading each row so a group reads down like a timetable. A row opens the job.
 */
@Composable
fun ScheduleList() {
    val schedule = LocalConversation.current.schedule
    val screens = LocalScreens.current
    Scaffold(topBar = { BackBar("定时任务", screens::back) }) { padding ->
        if (schedule == null || schedule.jobs.isEmpty()) {
            Unavailable("还没有定时任务", icon = painterResource(R.drawable.ic_schedule), modifier = Modifier.padding(padding))
            return@Scaffold
        }
        LazyColumn(Modifier.fillMaxSize().consumeWindowInsets(padding), contentPadding = padding) {
            items(schedule.errors) { error ->
                Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(painterResource(R.drawable.ic_error), null, Modifier.size(16.dp), tint = Tokens.danger.color)
                    Text(error, style = MaterialTheme.typography.bodySmall, color = Tokens.danger.color)
                }
            }
            val today = schedule.today
            if (today.isNotEmpty()) {
                item { Header("今天还会到") }
                items(today) { JobRow(it, it.next?.clock().orEmpty()) }
            }
            for ((cadence, slots) in schedule.timetable) {
                item { Header(cadence.title) }
                items(slots) { JobRow(it.job, if (it.day.isEmpty()) it.hour else "${it.day} ${it.hour}") }
            }
        }
    }
}

@Composable
private fun Header(title: String) {
    Text(title, Modifier.padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 4.dp), style = MaterialTheme.typography.labelLarge, color = secondary)
}

@Composable
private fun JobRow(job: Schedule.Job, time: String) {
    val screens = LocalScreens.current
    Row(
        Modifier.fillMaxWidth().clickable { screens.open(Route.Job(job.key)) }.padding(horizontal = 16.dp, vertical = 12.dp)
            .alpha(if (job.paused) 0.5f else 1f),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(time, style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = TABULAR), color = secondary)
        Text(job.title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(
            if (job.paused) "已暂停" else if (job.sends) "提醒你" else "交给 Dou 做",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.outline,
        )
    }
}

/**
 * One scheduled job, the same page whatever it does (Max, 2026-12-04: "都是定时任务，UI 不一样也不太好"): its name and
 * when it comes next, then quiet wells for the switch and the time, the instruction a 做 job carries, and its last runs;
 * 运行 is the one wide filled button at the foot, and the rest, deleting last, is under the overflow menu.
 */
@Composable
fun JobDetail(key: String) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val schedule = conversation.schedule
    val job = schedule?.jobs?.firstOrNull { it.key == key }
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var confirmsDelete by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    // A run lands in Feishu, not on this screen, so the button says it went: null, "正在运行…", then "已运行".
    var run by remember { mutableStateOf<String?>(null) }
    // What Max just switched to, shown at once until the schedule confirms it.
    var paused by remember(job?.paused) { mutableStateOf<Boolean?>(null) }
    // A switch on its way: the next waits for it, so the last one Max made is the one that lands.
    var switching by remember { mutableStateOf(false) }

    fun act(job: Schedule.Job, action: JobAction, then: (ok: Boolean) -> Unit = {}) = scope.launch {
        error = try {
            conversation.act(job, action)
            null
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            failure.reason()
        }
        then(error == null)
    }

    fun setEnabled(job: Schedule.Job, on: Boolean) {
        if (switching) return
        paused = !on
        switching = true
        act(job, if (on) JobAction.RESUME else JobAction.PAUSE) {
            if (!it) paused = null
            switching = false
        }
    }

    val isPaused = paused ?: job?.paused ?: false
    Scaffold(
        topBar = {
            BackBar("", screens::back) {
                if (job != null) Box {
                    IconButton(onClick = { menu = true }) { Icon(Icons.Default.MoreVert, "更多") }
                    DropdownMenu(menu, onDismissRequest = { menu = false }) {
                        DropdownMenuItem({ Text(if (isPaused) "恢复" else "暂停") }, onClick = { menu = false; setEnabled(job, isPaused) })
                        DropdownMenuItem({ Text("在笔记里看") }, onClick = { menu = false; screens.open(Route.Note(NoteReference(SCHEDULE_NOTE, job.line))) })
                        HorizontalDivider()
                        DropdownMenuItem({ Text("删除…", color = Tokens.danger.color) }, onClick = { menu = false; confirmsDelete = true })
                    }
                }
            }
        },
        bottomBar = {
            if (job != null) Button(
                onClick = {
                    run = "正在运行…"
                    act(job, JobAction.RUN) { ok ->
                        run = if (ok) "已运行" else null
                        if (ok) scope.launch {
                            delay(3000)
                            run = null
                        }
                    }
                },
                Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 12.dp).height(50.dp),
                enabled = schedule.sends && run == null,
            ) { Text(run ?: "运行", fontWeight = FontWeight.SemiBold) }
        },
    ) { padding ->
        if (job == null) {
            Unavailable("这个定时任务已经没有了", icon = painterResource(R.drawable.ic_schedule), modifier = Modifier.padding(padding))
            return@Scaffold
        }
        val secondaryInk = secondary
        Column(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
        ) {
            Text(job.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold, color = if (isPaused) secondaryInk else Color.Unspecified)
            // Nothing for a one-off job, whose 时间 is that day.
            val coming = if (isPaused) "已暂停" else job.next?.nextDay(job.shown.time)
                ?.takeUnless { job.shown.time.replace('\u00a0', ' ').startsWith(it) }?.let { "下次 $it" } ?: if (job.next == null) "不会再到" else null
            coming?.let {
                Text(it, Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = TABULAR), color = secondaryInk)
            }
            Well(Modifier.padding(top = 24.dp)) {
                WellRow("启用") { Switch(!isPaused, onCheckedChange = { setEnabled(job, it) }) }
                HorizontalDivider(Modifier.padding(start = 14.dp))
                WellRow("时间") { Text(job.shown.time, color = secondaryInk, style = tabular) }
            }
            if (job.name != null) {
                WellHeading("要做的事")
                Well { SelectionContainer { Text(job.shown.text, Modifier.fillMaxWidth().padding(14.dp)) } }
            }
            if (job.runs.isNotEmpty()) {
                WellHeading("最近")
                Well {
                    job.runs.asReversed().take(3).forEachIndexed { index, run ->
                        if (index > 0) HorizontalDivider(Modifier.padding(start = 14.dp))
                        WellRow(run.at.dayTime()) { Text(run.outcome(job.sends), color = secondaryInk) }
                    }
                }
            }
            error?.let { Text(it, Modifier.padding(top = 16.dp), style = MaterialTheme.typography.bodySmall, color = Tokens.danger.color) }
        }
        if (confirmsDelete) {
            AlertDialog(
                onDismissRequest = { confirmsDelete = false },
                title = { Text("删除「${job.title}」？") },
                confirmButton = {
                    TextButton(onClick = {
                        confirmsDelete = false
                        act(job, JobAction.DELETE) { if (it && screens.stack.lastOrNull() == Route.Job(key)) screens.back() }
                    }) { Text("删除", color = Tokens.danger.color) }
                },
                dismissButton = { TextButton(onClick = { confirmsDelete = false }) { Text("取消") } },
            )
        }
    }
}

private val tabular @Composable get() = MaterialTheme.typography.bodyLarge.copy(fontFeatureSettings = TABULAR)

/** A quiet ground holding rows that belong together. */
@Composable
private fun Well(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().background(Tokens.code.color, RoundedCornerShape(16.dp)), content = content)
}

@Composable
private fun WellRow(title: String, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = tabular)
        value()
    }
}

/** A well's name, above it. */
@Composable
private fun WellHeading(title: String) {
    Text(title, Modifier.padding(start = 14.dp, top = 24.dp, bottom = 8.dp), style = MaterialTheme.typography.labelLarge, color = secondary)
}
