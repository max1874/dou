package com.max1874.dou

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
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
    data object Tasks : Route
    data class Task(val id: String) : Route
    data object Settings : Route
}

/** Where the app is: the screens pushed onto the conversation and the sheets open over them, kept across rotation. */
class Screens : ViewModel() {
    val stack = mutableStateListOf<Route>(Route.Chat)
    var note by mutableStateOf<NoteReference?>(null)

    /** The scheduled job whose routine sheet is open, by key. */
    var job by mutableStateOf<String?>(null)

    fun push(route: Route) {
        stack += route
    }

    fun pop() {
        if (stack.size > 1) stack.removeAt(stack.lastIndex)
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
                entryProvider = entryProvider {
                    entry<Route.Chat> { ConversationScreen(conversation, screens::push, open) }
                    entry<Route.Jobs> { JobsScreen(conversation.schedule, screens::pop) { screens.job = it.key } }
                    entry<Route.Tasks> { TasksScreen(conversation.tasks, screens::pop) { item -> screens.push(Route.Task(item.id)) } }
                    entry<Route.Task> { route -> TaskScreen(conversation.items.firstOrNull { it.id == route.id }, screens::pop, open) }
                    entry<Route.Settings> {
                        ConnectScreen(
                            current = conversation.account,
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
            screens.note?.let { NoteSheet(it, conversation.client) { screens.note = null } }
        }
    }
}
