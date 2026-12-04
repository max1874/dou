package com.max1874.dou

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** Everything said, searched: newest first under a line per day, the results the conversation's own rows. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchScreen(initial: String) {
    val conversation = LocalConversation.current
    val screens = LocalScreens.current
    val field = rememberTextFieldState(initial)
    val focus = remember { FocusRequester() }
    val query = field.text.trim().toString()
    var items by remember { mutableStateOf(emptyList<Item>()) }
    var hasMore by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun load(more: Boolean) {
        val asked = query
        try {
            val client = conversation.client ?: throw DouError("还没连上 Dou。")
            val page = client.history(before = if (more) items.minOfOrNull { it.at } else null, limit = 30, query = asked)
            val known = if (more) items.mapTo(HashSet()) { it.id } else emptySet()
            items = (if (more) items else emptyList()) + page.items.filter { it.id !in known }
            hasMore = page.hasMore && page.items.isNotEmpty()
            error = null
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: Exception) {
            hasMore = false
            if (!more) error = failure.reason()
        }
        loading = false
    }

    LaunchedEffect(Unit) { focus.requestFocus() }
    // Typing waits a moment before asking, each new query drops the one before, and a connection back asks again.
    LaunchedEffect(query, conversation.client) {
        if (query.isEmpty()) return@LaunchedEffect
        loading = true
        delay(220)
        load(more = false)
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    BasicTextField(
                        state = field,
                        modifier = Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = "搜索说过的话" },
                        textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                        lineLimits = TextFieldLineLimits.SingleLine,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        decorator = { inner ->
                            Box(contentAlignment = Alignment.CenterStart) {
                                if (field.text.isEmpty()) Text("搜索说过的话", style = MaterialTheme.typography.bodyLarge, color = secondary)
                                inner()
                            }
                        },
                    )
                },
                navigationIcon = { IconButton(onClick = screens::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") } },
                actions = {
                    if (field.text.isNotEmpty()) IconButton(onClick = { field.setTextAndPlaceCursorAtEnd("") }) { Icon(Icons.Outlined.Close, "清除") }
                },
            )
        },
    ) { padding ->
        val inner = Modifier.padding(padding).consumeWindowInsets(padding).imePadding()
        when {
            // Empty until something is typed: the field above already says what this page is.
            query.isEmpty() -> Box(inner.fillMaxSize())
            error != null -> Unavailable("没能搜索", error, painterResource(R.drawable.ic_error), inner)
            items.isEmpty() -> if (loading) Unavailable(null, modifier = inner) else Unavailable("没有“$query”的结果", icon = rememberVectorPainter(Icons.Outlined.Search), modifier = inner)
            else -> LazyColumn(
                inner.fillMaxSize(),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(Tokens.exchangeGap),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                for ((day, found) in items.groupBy { it.at.beijingDay() }.toSortedMap(reverseOrder())) {
                    item(day) {
                        val (name, detail) = day.heading()
                        Text("$name $detail", Modifier.fillMaxWidth().semantics { heading() }, style = MaterialTheme.typography.bodySmall, color = secondary, textAlign = TextAlign.Center)
                    }
                    items(found.sortedByDescending { it.at }, key = { it.id }) { Box(Modifier.widthIn(max = Tokens.column)) { ItemView(it) } }
                }
                if (hasMore) item {
                    LaunchedEffect(items.size) { load(more = true) }
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                }
            }
        }
    }
}
