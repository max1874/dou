package com.max1874.dou

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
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
            Unavailable("还没有定时任务", "跟 Dou 说一声，比如「每天早上八点提醒我喝水」。", painterResource(R.drawable.ic_schedule), Modifier.padding(padding))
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

/** One scheduled job: on or off, what it does, when it comes, its latest runs, a trial run and deleting it. */
@Composable
fun JobDetail(key: String) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val schedule = conversation.schedule
    val job = schedule?.jobs?.firstOrNull { it.key == key }
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var confirmsDelete by remember { mutableStateOf(false) }
    // A trial run lands in Feishu, not on this screen, so the button says it went: null, "正在试跑", then "已试跑".
    var trial by remember { mutableStateOf<String?>(null) }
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

    Scaffold(topBar = { BackBar(job?.title ?: "定时任务", screens::back) }) { padding ->
        if (job == null) {
            Unavailable("这个定时任务已经没有了", icon = painterResource(R.drawable.ic_schedule), modifier = Modifier.padding(padding))
            return@Scaffold
        }
        val sends = schedule.sends
        val isPaused = paused ?: job.paused
        Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(if (isPaused) "已暂停" else "已启用", Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                Switch(!isPaused, onCheckedChange = { on ->
                    if (switching) return@Switch
                    paused = !on
                    switching = true
                    act(job, if (on) JobAction.RESUME else JobAction.PAUSE) {
                        if (!it) paused = null
                        switching = false
                    }
                })
            }
            error?.let { Text(it, Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodySmall, color = Tokens.danger.color) }
            Section(if (job.sends) "到点提醒你（发到飞书）" else "到点交给 Dou 做（回答发到飞书）") {
                job.name?.let { Text(it, fontWeight = FontWeight.Medium) }
                SelectionContainer { Text(job.text) }
            }
            Section("什么时候") {
                Row {
                    Text(job.time, Modifier.weight(1f))
                    Text(if (isPaused) "已暂停，不会到" else job.next?.let { "下次 " + it.dayWeekdayTime() } ?: "不会再到", color = secondary)
                }
            }
            Section("执行记录") {
                if (job.runs.isEmpty()) Text("还没跑过", color = secondary)
                for (run in job.runs.asReversed()) Text(run.line, style = MaterialTheme.typography.bodyLarge.copy(fontFeatureSettings = TABULAR))
            }
            Column(Modifier.padding(horizontal = 4.dp, vertical = 12.dp)) {
                TextButton(onClick = { screens.open(Route.Note(NoteReference(SCHEDULE_NOTE, job.line))) }) { Text("在笔记里看 · 第 ${job.line} 行") }
                Row {
                    TextButton(enabled = sends && trial == null, onClick = {
                        trial = "正在试跑"
                        act(job, JobAction.RUN) { ok ->
                            trial = if (ok) "已试跑" else null
                            if (ok) scope.launch {
                                delay(3000)
                                trial = null
                            }
                        }
                    }) { Text(trial ?: "试跑") }
                    TextButton(onClick = { confirmsDelete = true }) { Text("删除…", color = Tokens.danger.color) }
                }
            }
            Text(
                "内容和时间跟 Dou 说一声就能改。" + if (sends) "" else "定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发和试跑。",
                Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodySmall, color = secondary,
            )
        }
        if (confirmsDelete) {
            AlertDialog(
                onDismissRequest = { confirmsDelete = false },
                title = { Text("删除这个定时任务？") },
                text = { Text("删掉「${job.title}」后，到点不再执行。") },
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

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
    Header(title)
    Column(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp), content = content)
}
