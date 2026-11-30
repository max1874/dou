package com.max1874.dou

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.ui.NavDisplay

/** Screens pushed onto the conversation. */
sealed interface Route {
    data object Chat : Route
    data object Jobs : Route
    data object MailWatch : Route

    /** Dou himself, behind his face: what he is doing, today, what comes next. */
    data object Dou : Route
    data object Settings : Route
}

/** A checked pairing link: one to put in place of the pairing there is, or why it does not connect. */
sealed interface Opened {
    data class Replace(val account: Account) : Opened
    data class Failed(val reason: String) : Opened
}

/** Where the app is: the screens pushed onto the conversation and the sheets open over them, kept across rotation. */
class Screens : ViewModel() {
    val stack = mutableStateListOf<Route>(Route.Chat)
    var note by mutableStateOf<NoteReference?>(null)

    /** The scheduled job whose routine sheet is open, by key. */
    var job by mutableStateOf<String?>(null)

    /** The item the conversation scrolls to once it shows again, by id. */
    var revealing by mutableStateOf<String?>(null)

    /** A pairing link opened from outside the app, once checked, until Max answers. */
    var opened by mutableStateOf<Opened?>(null)

    fun push(route: Route) {
        stack += route
    }

    fun pop() {
        if (stack.size > 1) stack.removeAt(stack.lastIndex)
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
        stack.retainAll { it == Route.Chat }
        note = null
        job = null
    }
}

@Composable
fun DouApp(conversation: Conversation, screens: Screens, dark: Boolean? = null) {
    DouTheme(dark ?: isSystemInDarkTheme()) {
        val open = { reference: NoteReference -> screens.note = reference }
        if (conversation.account == null) {
            ConnectScreen(current = null, connect = conversation::use)
        } else {
            NavDisplay(
                backStack = screens.stack,
                onBack = screens::pop,
                transitionSpec = { panel(forward = true) },
                popTransitionSpec = { panel(forward = false) },
                predictivePopTransitionSpec = { panel(forward = false, hand = true) },
                entryProvider = entryProvider {
                    entry<Route.Chat> { ConversationScreen(conversation, screens, open) }
                    entry<Route.Jobs> { JobsScreen(conversation.schedule, screens::pop) { screens.job = it.key } }
                    entry<Route.Dou> {
                        DouScreen(conversation, screens::pop, { screens.job = it.key }, { screens.push(Route.Jobs) },
                            { screens.push(Route.MailWatch) }, { screens.push(Route.Settings) }) { item ->
                            screens.revealing = item.id
                            screens.pop()
                        }
                    }
                    entry<Route.MailWatch> { MailWatchScreen(conversation, screens::pop) }
                    entry<Route.Settings> {
                        ConnectScreen(
                            current = conversation.account,
                            connection = conversation.connection,
                            connect = {
                                conversation.use(it)
                                screens.pop()
                            },
                            back = screens::pop,
                            forget = {
                                conversation.forget()
                                screens.reset()
                            },
                        )
                    }
                },
            )
            screens.job?.let { RoutineSheet(it, conversation, open) { screens.job = null } }
            screens.note?.let { reference ->
                key(conversation.account, reference) {
                    NoteSheet(reference, conversation.client) { screens.note = null }
                }
            }
        }
        screens.opened?.let { opened ->
            val close = { screens.opened = null }
            AlertDialog(
                onDismissRequest = close,
                title = { Text(if (opened is Opened.Replace) "换成这个新的配对？" else "没能配对") },
                text = {
                    Text(
                        when (opened) {
                            is Opened.Replace -> "这台手机之后用这个链接连主 Mac 上的 Dou，原来的配对不再用。"
                            is Opened.Failed -> opened.reason
                        },
                    )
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
