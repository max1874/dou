package com.max1874.dou

import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.unit.IntOffset
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.ui.NavDisplay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import java.util.UUID

/** The one screen, the conversation, and what pushes over it and comes back. */
sealed interface Route {
    data object Conversation : Route
    data object Schedule : Route
    data class Job(val key: String) : Route
    data class Note(val reference: NoteReference) : Route
    data class Search(val text: String = "") : Route
    data class Thread(val task: Int) : Route
    data object Account : Route
}

/** A checked pairing link: one to put in place of the pairing there is, or why it does not connect. */
sealed interface Opened {
    data class Replace(val account: Account) : Opened
    data class Failed(val reason: String) : Opened
}

/** Something that failed on this phone (a send, a stop, an undo): shown here only, never kept by Dou. */
class LocalLine(val text: String) {
    val id = UUID.randomUUID().toString()
    val at = System.currentTimeMillis()
}

/** Where the app is, kept across rotation: the screens pushed over the conversation and what is shown over them. */
class Screens : ViewModel() {
    val stack = mutableStateListOf<Route>(Route.Conversation)
    val lines = mutableStateListOf<LocalLine>()
    var viewing by mutableStateOf<ImageBitmap?>(null)

    /** A pairing link opened from outside the app, once checked, until Max answers. */
    var opened by mutableStateOf<Opened?>(null)

    fun open(route: Route) {
        stack += route
    }

    fun back() {
        if (stack.size > 1) stack.removeAt(stack.lastIndex)
    }

    /** Runs [work], and says in the conversation why it failed; [failed] gives a pressed button back. */
    fun attempt(failed: () -> Unit = {}, work: suspend () -> Unit) = viewModelScope.launch {
        try {
            work()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            lines += LocalLine(error.reason())
            failed()
        }
    }

    /** Pairs with [account] and shows its conversation, or says why the pairing could not be saved. */
    fun adopt(account: Account, conversation: Conversation) {
        opened = try {
            conversation.use(account)
            reset()
            null
        } catch (error: Exception) {
            Opened.Failed(error.reason())
        }
    }

    fun reset() {
        stack.retainAll { it == Route.Conversation }
        lines.clear()
    }

    /**
     * Debug builds: reaches the screen `--es show` names once the conversation has loaded, so it can be photographed
     * without anyone tapping: `schedule`, `job:<text>`, `note:<path>:<line>`, `search:<text>`, `thread:<task>` or `account`.
     */
    fun rehearse(show: String, conversation: Conversation) = viewModelScope.launch {
        if (show != "account") snapshotFlow { conversation.items.isNotEmpty() && conversation.schedule != null }.first { it }
        val note = Regex("note:(.+):(\\d+)").matchEntire(show)
        val job = conversation.schedule?.jobs?.firstOrNull { show.startsWith("job:") && show.removePrefix("job:") in it.text }
        val routes = when {
            note != null -> listOf(Route.Note(NoteReference(note.groupValues[1], note.groupValues[2].toInt())))
            job != null -> listOf(Route.Schedule, Route.Job(job.key))
            show.startsWith("search") -> listOf(Route.Search(show.substringAfter(':', "")))
            show.startsWith("thread:") -> listOf(Route.Thread(show.removePrefix("thread:").toInt()))
            show == "schedule" -> listOf(Route.Schedule)
            show == "account" -> listOf(Route.Account)
            else -> emptyList()
        }
        stack.addAll(routes)
    }
}

val LocalConversation = staticCompositionLocalOf<Conversation> { error("no conversation") }
val LocalScreens = staticCompositionLocalOf<Screens> { error("no screens") }

@Composable
fun DouApp(conversation: Conversation, screens: Screens, dark: Boolean? = null) {
    DouTheme(dark ?: isSystemInDarkTheme()) {
        CompositionLocalProvider(LocalConversation provides conversation, LocalScreens provides screens) {
            if (conversation.account == null) {
                ConnectScreen()
            } else {
                // Failures from before the connection came back no longer hold.
                LaunchedEffect(conversation.connection) {
                    if (conversation.connection == Conversation.Connection.Online) screens.lines.clear()
                }
                NavDisplay(
                    backStack = screens.stack,
                    onBack = screens::back,
                    transitionSpec = { panel(forward = true) },
                    popTransitionSpec = { panel(forward = false) },
                    predictivePopTransitionSpec = { panel(forward = false, hand = true) },
                    entryProvider = entryProvider {
                        entry<Route.Conversation> { ConversationScreen() }
                        entry<Route.Schedule> { ScheduleList() }
                        entry<Route.Job> { JobDetail(it.key) }
                        entry<Route.Note> { key(conversation.account) { NoteView(it.reference) } }
                        entry<Route.Search> { SearchScreen(it.text) }
                        entry<Route.Thread> { ThreadScreen(it.task) }
                        entry<Route.Account> { ConnectScreen() }
                    },
                )
                screens.viewing?.let { ImageViewer(it) { screens.viewing = null } }
            }
            screens.opened?.let { opened ->
                val close = { screens.opened = null }
                AlertDialog(
                    onDismissRequest = close,
                    title = { Text(if (opened is Opened.Replace) "换成这个新的配对？" else "没能配对") },
                    text = {
                        Text(when (opened) {
                            is Opened.Replace -> "这台手机之后用这个链接连主 Mac 上的 Dou，原来的配对不再用。"
                            is Opened.Failed -> opened.reason
                        })
                    },
                    confirmButton = {
                        TextButton(onClick = {
                            close()
                            if (opened is Opened.Replace) screens.adopt(opened.account, conversation)
                        }) { Text(if (opened is Opened.Replace) "换成新的" else "好") }
                    },
                    dismissButton = { if (opened is Opened.Replace) TextButton(onClick = close) { Text("取消") } },
                )
            }
        }
    }
}

/**
 * A screen pushed from the edge over the one below, which drifts a quarter of the way; back is the reverse, the leaving
 * screen on top. A back gesture seeks the transition by its progress, so it runs linearly under the finger.
 */
private fun panel(forward: Boolean, hand: Boolean = false): ContentTransform {
    val spec: FiniteAnimationSpec<IntOffset> = if (hand) tween(Tokens.Duration.panel, easing = LinearEasing) else Motion.PANEL.spec()
    return if (forward) {
        ContentTransform(slideInHorizontally(spec) { it }, slideOutHorizontally(spec) { -it / 4 })
    } else {
        ContentTransform(slideInHorizontally(spec) { -it / 4 }, slideOutHorizontally(spec) { it }, targetContentZIndex = -1f)
    }
}
