package com.max1874.dou

import android.animation.ValueAnimator
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.IntOffset

/**
 * Dou's one motion language (`DESIGN.md`, "Motion"; Apple: `DouKit/Motion.swift`): every animated state change names the
 * kind of change it is, so the same kind moves the same way on every screen. Springs never bounce, so a change that is
 * interrupted carries on from where it is; their stiffness is (2π/T)² of the Apple duration T, so both platforms feel the
 * same. Compose scales every animation by the system's animator duration, so "remove animations" needs nothing here.
 */
enum class Motion {
    /** Press and enabled: colour and opacity only, fast enough for things done again and again. */
    PRESS,

    /** Something replaced where it stands: an icon, a word, a number, a status. */
    SWAP,

    /** A small part arriving or leaving: the status line, an error, a loaded image. */
    PRESENCE,

    /** A fold opening or closing and pushing what is below it. */
    EXPAND,

    /** A pushed screen sliding in from the edge. */
    PANEL,

    /** A selection moving to another option. */
    SLIDE;

    fun <T> spec(): FiniteAnimationSpec<T> = when (this) {
        PRESS -> tween(120, easing = EaseOut)
        SWAP -> spring(1f, 1200f)
        PRESENCE -> spring(1f, 700f)
        EXPAND -> spring(1f, 600f)
        PANEL -> spring(1f, 450f)
        SLIDE -> spring(1f, 800f)
    }
}

/**
 * [value] while there is one, arriving from and leaving towards [edge] as a presence does: it fades in while its height
 * opens, and leaves faster than it came, still showing the last value.
 */
@Composable
fun <T : Any> Presence(value: T?, edge: Alignment.Vertical = Alignment.Bottom, content: @Composable (T) -> Unit) {
    val last = remember { Held<T>() }
    if (value != null) last.value = value
    AnimatedVisibility(
        value != null,
        enter = fadeIn(Motion.PRESENCE.spec()) + expandVertically(Motion.PRESENCE.spec(), expandFrom = edge),
        exit = fadeOut(Motion.SWAP.spec()) + shrinkVertically(Motion.SWAP.spec(), shrinkTowards = edge),
        label = "presence",
    ) {
        // Reading [value] itself, not only the holder, makes a new value recompose what is already shown.
        (value ?: last.value)?.let { content(it) }
    }
}

private class Held<T> {
    var value: T? = null
}

/** What a fold reveals: it fades in from under its header while the fold opens, on the same spring as the chevron. */
@Composable
fun Fold(expanded: Boolean, content: @Composable () -> Unit) {
    AnimatedVisibility(
        expanded,
        enter = fadeIn(Motion.EXPAND.spec()) + expandVertically(Motion.EXPAND.spec(), expandFrom = Alignment.Top),
        exit = fadeOut(Motion.EXPAND.spec()) + shrinkVertically(Motion.EXPAND.spec(), shrinkTowards = Alignment.Top),
        label = "fold",
    ) {
        content()
    }
}

/** [target] shown where it stands, the old one fading out as the new one fades in. */
@Composable
fun <S> Swap(
    target: S,
    modifier: Modifier = Modifier,
    contentAlignment: Alignment = Alignment.CenterStart,
    content: @Composable AnimatedContentScope.(S) -> Unit,
) {
    AnimatedContent(
        target,
        modifier,
        transitionSpec = {
            (fadeIn(Motion.SWAP.spec()) togetherWith fadeOut(Motion.SWAP.spec()))
                .using(SizeTransform(clip = false) { _, _ -> Motion.SWAP.spec() })
        },
        contentAlignment = contentAlignment,
        label = "swap",
        content = content,
    )
}

/**
 * A screen pushed from the right edge over the one below, which drifts a quarter of the way left; [forward] false is the
 * way back, the leaving screen staying on top. A back gesture ([hand]) seeks the transition by its progress, so it runs
 * linearly and the screen stays under the finger; the gesture gives it its pace.
 */
fun panel(forward: Boolean, hand: Boolean = false): ContentTransform {
    val spec: FiniteAnimationSpec<IntOffset> = if (hand) tween(300, easing = LinearEasing) else Motion.PANEL.spec()
    return if (forward) {
        ContentTransform(slideInHorizontally(spec) { it }, slideOutHorizontally(spec) { -it / 4 })
    } else {
        ContentTransform(slideInHorizontally(spec) { -it / 4 }, slideOutHorizontally(spec) { it }, targetContentZIndex = -1f)
    }
}

/**
 * The one loop in Dou: a dot breathing while Dou works, 0.3 ↔ 0.9 and 0.8 s each way. With the system's animations off
 * an endless animation would only stand at one end, so it stands still at 0.75 instead.
 */
@Composable
fun Modifier.breathing(): Modifier {
    if (!ValueAnimator.areAnimatorsEnabled()) return alpha(0.75f)
    val level = rememberInfiniteTransition(label = "breathing")
        .animateFloat(0.3f, 0.9f, infiniteRepeatable(tween(800, easing = EaseInOut), RepeatMode.Reverse), label = "alpha")
    return graphicsLayer { alpha = level.value }
}
