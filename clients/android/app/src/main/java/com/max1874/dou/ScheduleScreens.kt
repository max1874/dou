package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The jobs in 定时任务.md as a timetable (`DESIGN.md`, "划线"), kept current by the conversation's stream: what still comes
 * today first, then every job under how often it comes, the hour leading each row. Each opens its routine sheet.
 */
@Composable
fun JobsScreen(schedule: Schedule?, back: () -> Unit, open: (Schedule.Job) -> Unit) {
    val missing = when {
        schedule == null -> null to null
        // Lines Dou cannot read are shown in the list, so the schedule is empty only without them too.
        schedule.jobs.isEmpty() && schedule.errors.isEmpty() -> "没有定时任务" to "跟 Dou 说什么时候提醒你什么。"
        else -> null
    }
    Scaffold(topBar = { BackTopBar("定时任务", back) }) { padding ->
        PlaceholderOver(missing) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
                if (schedule != null) {
                    if (!schedule.sends) {
                        item {
                            ListItem(
                                headlineContent = { Text("定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发。") },
                                leadingContent = { Icon(Icons.Outlined.Info, contentDescription = null) },
                            )
                        }
                    }
                    val today = schedule.today
                    if (today.isNotEmpty()) {
                        item {
                            // Inset less than the groups, so the rows inside line up with theirs.
                            Column(Modifier.padding(horizontal = 8.dp, vertical = 8.dp).clip(RoundedCornerShape(16.dp)).background(Dou.colors.chip)) {
                                today.forEachIndexed { index, job ->
                                    JobRow(job, "今天", job.next?.clock().orEmpty(), inset = 14.dp, divided = index > 0) { open(job) }
                                }
                            }
                        }
                    }
                    for ((cadence, slots) in schedule.timetable) {
                        item(key = cadence) {
                            Row(
                                Modifier.padding(start = 22.dp, top = 24.dp, bottom = 10.dp).semantics { heading() },
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(cadence.title, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold, color = Dou.colors.text)
                                Text("${slots.size}", style = MaterialTheme.typography.bodySmall, color = Dou.colors.faint)
                            }
                        }
                        items(slots, key = { it.job.key }) { slot -> JobRow(slot.job, slot.day, slot.hour, inset = 22.dp, divided = true) { open(slot.job) } }
                    }
                    if (schedule.jobs.isNotEmpty()) item { Footnote("要加一条或改内容和时间，跟 Dou 说。") }
                    if (schedule.errors.isNotEmpty()) {
                        item { SectionHeader("有 ${schedule.errors.size} 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。") }
                        items(schedule.errors) { ListItem(headlineContent = { Text(it, style = MaterialTheme.typography.bodyMedium) }) }
                    }
                }
            }
        }
    }
}

/** A job in the timetable: its hour, with the day under it unless it comes every day, then what it says; [divided] rules it off from the row above. */
@Composable
private fun JobRow(job: Schedule.Job, day: String, hour: String, inset: Dp, divided: Boolean, open: () -> Unit) {
    val colors = Dou.colors
    val ink = if (job.paused) colors.faint else colors.text
    Column(Modifier.clickable(onClick = open).padding(horizontal = inset)) {
        if (divided) HorizontalDivider(color = colors.line)
        Row(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
            Column(Modifier.width(92.dp)) {
                Text(hour, style = MaterialTheme.typography.bodyLarge.copy(fontFeatureSettings = "tnum"), fontWeight = FontWeight.Medium, color = ink)
                if (day.isNotEmpty()) Text(day, style = MaterialTheme.typography.bodySmall, color = if (job.paused) colors.faint else colors.sub)
            }
            Column(Modifier.weight(1f)) {
                Text(job.title, style = MaterialTheme.typography.bodyLarge, color = ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Swap(if (job.paused) "已暂停" else if (job.sends) "提醒你" else "交给 Dou 做") {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = if (job.sends || job.paused) colors.faint else colors.sub)
                }
            }
        }
    }
}

/**
 * One job as Grok's Routine shows it: on or off, delete, a test run, what it sends, how and when, its runs, and its line in
 * the note. Its text and time are changed by asking Dou. The sheet reads the job from the live schedule, so it updates
 * itself after an action and closes when the job is gone.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RoutineSheet(key: String, conversation: Conversation, open: (NoteReference) -> Unit, dismiss: () -> Unit) {
    val schedule = conversation.schedule
    val job = schedule?.jobs?.firstOrNull { it.key == key }
    LaunchedEffect(job == null) { if (job == null) dismiss() }
    job ?: return

    val colors = Dou.colors
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var error by remember(key) { mutableStateOf<String?>(null) }
    var deleting by remember(key) { mutableStateOf(false) }
    // The switch follows the tap at once, not the round trip; 试跑 lands in Feishu, so its button says it went.
    var enabling by remember(key, job.paused) { mutableStateOf<Boolean?>(null) }
    var trial by remember(key) { mutableStateOf<String?>(null) }
    // A switch on its way: the next one waits for it, so the last one Max made is the one that lands.
    var switching by remember(key) { mutableStateOf(false) }

    fun act(action: JobAction) {
        error = null
        scope.launch {
            try {
                conversation.act(job, action)
                if (action == JobAction.RUN) {
                    // Says it went for a moment, then can run again.
                    trial = "已试跑"
                    delay(3_000)
                    trial = null
                }
            } catch (failure: CancellationException) {
                throw failure
            } catch (failure: Exception) {
                error = failure.reason()
                enabling = null
                if (action == JobAction.RUN) trial = null
            } finally {
                if (action == JobAction.PAUSE || action == JobAction.RESUME) switching = false
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = sheet,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
        containerColor = colors.win,
        dragHandle = { Box(Modifier.padding(top = 16.dp, bottom = 12.dp).size(36.dp, 5.dp).background(colors.line, RoundedCornerShape(3.dp))) },
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 16.dp).navigationBarsPadding()) {
            Row(Modifier.padding(bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.size(32.dp).background(colors.sel, CircleShape)
                        .clickable(onClickLabel = "关闭") { scope.launch { sheet.hide() }.invokeOnCompletion { dismiss() } },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Close, contentDescription = "关闭", modifier = Modifier.size(18.dp))
                }
                Text("定时任务", Modifier.weight(1f), fontSize = 16.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Spacer(Modifier.size(32.dp))
            }
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Switch(
                        checked = enabling ?: !job.paused,
                        onCheckedChange = onCheck@{
                            if (switching) return@onCheck
                            enabling = it
                            switching = true
                            act(if (it) JobAction.RESUME else JobAction.PAUSE)
                        },
                        colors = SwitchDefaults.colors(
                            checkedTrackColor = colors.ok, checkedThumbColor = Color.White, checkedBorderColor = Color.Transparent,
                        ),
                    )
                    Swap(enabling ?: !job.paused, Modifier.weight(1f)) { on ->
                        Text(if (on) "已启用" else "已暂停", style = MaterialTheme.typography.bodyMedium)
                    }
                    Pill("删除") { deleting = true }
                    Pill(trial ?: "试跑", primary = true, enabled = schedule.sends && trial == null) {
                        trial = "正在试跑"
                        act(JobAction.RUN)
                    }
                }
                error?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
                Labeled(if (job.action == "做") "到点交给 Dou 做（回答发到飞书）" else "到点提醒你（发到飞书）") {
                    job.name?.let { Text(it, fontWeight = FontWeight.SemiBold) }
                    Text(job.text)
                }
                Labeled("什么时候") {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        Icon(painterResource(R.drawable.ic_schedule), contentDescription = null, modifier = Modifier.size(12.dp))
                        Text(job.time)
                    }
                    Swap(if (job.paused) "已暂停" else job.next?.let { "下次：" + it.dayWeekdayTime() } ?: "不会再到") {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = colors.sub)
                    }
                }
                Column {
                    val history = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.5.sp)
                    Label("执行记录")
                    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        if (job.runs.isEmpty()) Text("还没跑过", style = history, color = colors.sub)
                        // Newest first, as the mockup lists them.
                        for (run in job.runs.asReversed()) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Box(Modifier.size(7.dp).background(colors.ok, CircleShape))
                                Text(run.line, style = history)
                            }
                        }
                    }
                }
                Text(
                    "在笔记里看 · ${SCHEDULE_NOTE.substringBeforeLast('.')} · 第 ${job.line} 行",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.sub,
                    modifier = Modifier.clickable { open(NoteReference(SCHEDULE_NOTE, job.line)) },
                )
                Text(
                    "内容和时间跟 Dou 说一声就能改。" + if (schedule.sends) "" else "定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发。",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.faint,
                )
            }
        }
    }

    if (deleting) {
        AlertDialog(
            onDismissRequest = { deleting = false },
            title = { Text("删除这个定时任务？") },
            text = { Text("删掉「${job.title}」后，到点不再执行。") },
            confirmButton = {
                TextButton(onClick = {
                    deleting = false
                    act(JobAction.DELETE)
                }) { Text("删除", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { deleting = false }) { Text("取消") } },
        )
    }
}

/** A field of the routine: the grey label above a bordered box. */
@Composable
private fun Labeled(label: String, content: @Composable ColumnScope.() -> Unit) {
    Column {
        Label(label)
        SelectionContainer {
            ProvideTextStyle(MaterialTheme.typography.bodyMedium) {
                Column(
                    Modifier.fillMaxWidth()
                        .background(Dou.colors.field, RoundedCornerShape(12.dp))
                        .border(1.dp, Dou.colors.line, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    content = content,
                )
            }
        }
    }
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = Dou.colors.sub, modifier = Modifier.padding(bottom = 6.dp))
}
