package com.max1874.dou

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * Dou himself (`DESIGN.md`, "大刀阔斧"; the phone's form of the Mac's column beside the conversation): his face and the one
 * thing to know about him now, what he got done today, and what he will do next. A row of today goes back to it in the
 * conversation ([reveal]); a row of next opens the job.
 */
@Composable
fun DouScreen(
    conversation: Conversation,
    back: () -> Unit,
    openJob: (Schedule.Job) -> Unit,
    showJobs: () -> Unit,
    showMail: () -> Unit,
    showConnection: () -> Unit,
    reveal: (Item) -> Unit,
) {
    val jobs = conversation.schedule?.jobs.orEmpty()
    // Only what left something outside the conversation: a note changed, a job added, a background task finished.
    val day = beijingToday()
    val today = conversation.items.filter {
        it.at.beijingDay() == day &&
            (it.changes.isNotEmpty() || it.events.isNotEmpty() || (it.background && it.status == Item.Status.DONE))
    }.asReversed()
    val next = jobs.filter { !it.paused && it.next != null }.sortedBy { it.next }.take(5)
    var showsAll by rememberSaveable { mutableStateOf(false) }

    Scaffold(topBar = { BackTopBar("", back) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 32.dp)) {
            Header(conversation, jobs, showConnection)
            if (today.isNotEmpty()) {
                Heading("今天")
                for (item in today.take(6)) TodayRow(item, jobs) { reveal(item) }
                if (today.size > 6) {
                    Fold(showsAll) { Column { for (item in today.drop(6)) TodayRow(item, jobs) { reveal(item) } } }
                    Link(if (showsAll) "收起" else "还有 ${today.size - 6} 件") { showsAll = !showsAll }
                }
            }
            if (next.isNotEmpty()) {
                Heading("接下来")
                for (job in next) {
                    val at = job.next!!
                    val dayName = when (at.beijingDay()) {
                        day -> "今天"
                        day.plusDays(1) -> "明天"
                        else -> at.beijingDay().heading().let { (name, detail) -> "$name $detail" }
                    }
                    PanelRow(
                        if (job.sends) rememberVectorPainter(Icons.Outlined.Notifications) else painterResource(R.drawable.ic_schedule),
                        job.title, dayName, at.clock(),
                    ) { openJob(job) }
                }
            }
            Box(Modifier.padding(top = 14.dp)) { Link("全部定时任务 ›", onClick = showJobs) }
            Link("新邮件提醒 ›", onClick = showMail)
            Link("连接 ›", onClick = showConnection)
        }
    }
}

/** Dou's face, his name, and the one thing to know about him now: connecting, unreachable, at work on something, or there. */
@Composable
private fun Header(conversation: Conversation, jobs: List<Schedule.Job>, showConnection: () -> Unit) {
    val colors = Dou.colors
    val active = conversation.items.filter { it.isActive }
    // What he is working on, before what waits for it.
    val shown = active.lastOrNull { it.status == Item.Status.RUNNING } ?: active.lastOrNull()
    val connection = conversation.connection
    val status = when (connection) {
        Conversation.Connection.Connecting -> "正在连接…"
        is Conversation.Connection.Offline -> if (connection.unpaired) "这台手机的配对失效了，点这里重新配对" else "连不上：${connection.reason}"
        Conversation.Connection.Online -> when (shown) {
            null -> "在线 · " + if (conversation.feishu) "飞书已开" else "飞书没开"
            else -> {
                val doing = if (shown.status == Item.Status.QUEUED) "排着队" else if (shown.background) "在后台做" else "在做"
                val more = if (active.size > 1) " · 还有 ${active.size - 1} 件" else ""
                "$doing：${shown.title(jobs)}$more"
            }
        }
    }
    // Offline, the line reconnects now instead of waiting out the retry; a refused pairing leads to pairing again.
    val tap: (() -> Unit)? = (connection as? Conversation.Connection.Offline)?.let { if (it.unpaired) showConnection else conversation::retry }
    Row(Modifier.padding(top = 4.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Logo(56.dp, online = connection == Conversation.Connection.Online)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text("Dou", style = MaterialTheme.typography.titleLarge.copy(fontSize = 20.sp))
            Swap(status) {
                Text(
                    it,
                    Modifier.then(if (tap != null) Modifier.clickable(onClick = tap) else Modifier),
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (connection is Conversation.Connection.Offline) MaterialTheme.colorScheme.error else colors.sub,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            // Stopping is here as well as in the composer, since work in the background has no composer to stop it from.
            if (connection == Conversation.Connection.Online && shown != null) Stop(shown, conversation::stop)
        }
    }
}

/** 停止 for what Dou is on, saying 正在停止 until the item stops, and why when it could not. */
@Composable
private fun Stop(item: Item, stop: suspend (Item) -> Unit) {
    val scope = rememberCoroutineScope()
    var stopping by remember(item.id) { mutableStateOf(false) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }
    Column(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Pill(if (stopping) "正在停止" else "停止", icon = R.drawable.ic_stop, enabled = !stopping) {
            stopping = true
            error = null
            scope.launch {
                try {
                    stop(item)
                } catch (failure: CancellationException) {
                    throw failure
                } catch (failure: Exception) {
                    error = failure.reason()
                    stopping = false
                }
            }
        }
        Presence(error) { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
    }
}

/**
 * How an item reads on this page and in the status line: what was asked, its first line; a scheduled one by its job's
 * name, as the Mac's `Entry`.
 */
private fun Item.title(jobs: List<Schedule.Job>) =
    if (entrance == Item.Entrance.SCHEDULE) Scheduled(this, jobs).name
    else words.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() }
        ?: if (files.isNotEmpty()) "发了文件" else if (images.isNotEmpty()) "发了图片" else "说了一句"

@Composable
private fun TodayRow(item: Item, jobs: List<Schedule.Job>, open: () -> Unit) {
    val detail = item.events.firstOrNull()
        ?: item.changes.takeIf { it.isNotEmpty() }?.let { paths -> "改了 " + paths.joinToString("、") { it.noteName } }
        ?: item.text.lineSequence().firstOrNull { it.isNotBlank() }?.let { if (item.verbatim) it else plainLine(it) }.orEmpty()
    val icon = when {
        item.changes.isNotEmpty() -> painterResource(R.drawable.ic_doc)
        item.events.isNotEmpty() -> painterResource(R.drawable.ic_schedule)
        else -> rememberVectorPainter(Icons.Filled.Check)
    }
    PanelRow(icon, item.title(jobs), detail, item.at.clock(), open)
}

@Composable
private fun PanelRow(icon: Painter, title: String, detail: String, time: String, open: () -> Unit) {
    val colors = Dou.colors
    Row(
        Modifier.fillMaxWidth().clickable(onClick = open).padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(34.dp).background(colors.chip, RoundedCornerShape(10.dp)), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = colors.sub, modifier = Modifier.size(17.dp))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp, lineHeight = 21.sp), fontWeight = FontWeight.Medium, color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (detail.isNotEmpty()) Text(detail, style = MaterialTheme.typography.bodySmall, color = colors.sub, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(time, style = MaterialTheme.typography.bodySmall.copy(fontFeatureSettings = "tnum"), color = colors.sub)
    }
}

@Composable
private fun Heading(title: String) {
    Text(
        title,
        Modifier.padding(top = 22.dp, bottom = 4.dp).semantics { heading() },
        style = MaterialTheme.typography.bodyMedium,
        fontWeight = FontWeight.SemiBold,
        color = Dou.colors.text,
    )
}

@Composable
private fun Link(text: String, onClick: () -> Unit) {
    Text(
        text,
        Modifier.clickable(onClick = onClick).padding(vertical = 8.dp),
        style = MaterialTheme.typography.bodyMedium,
        color = Dou.colors.sub,
    )
}
