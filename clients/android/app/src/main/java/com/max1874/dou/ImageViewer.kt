package com.max1874.dou

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/** A conversation picture at screen size: pinch or double-tap to zoom toward the fingers, drag to pan, back closes. */
@Composable
fun ImageViewer(image: ImageBitmap, close: () -> Unit) {
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        var scale by remember { mutableFloatStateOf(1f) }
        var offset by remember { mutableStateOf(Offset.Zero) }

        // Keeps the point under the fingers still as the picture grows, and the picture within its edges.
        fun transform(viewport: IntSize, focus: Offset, pan: Offset, next: Float) {
            val fit = minOf(viewport.width.toFloat() / image.width, viewport.height.toFloat() / image.height)
            val maxX = ((image.width * fit * next - viewport.width) / 2).coerceAtLeast(0f)
            val maxY = ((image.height * fit * next - viewport.height) / 2).coerceAtLeast(0f)
            val anchor = focus - Offset(viewport.width / 2f, viewport.height / 2f)
            val target = anchor + (offset - anchor) * (next / scale) + pan
            offset = Offset(target.x.coerceIn(-maxX, maxX), target.y.coerceIn(-maxY, maxY))
            scale = next
        }

        Box(Modifier.fillMaxSize().background(Color.Black)) {
            Image(
                image, "图片",
                Modifier.fillMaxSize()
                    .pointerInput(Unit) { detectTransformGestures { focus, pan, zoom, _ -> transform(size, focus, pan, (scale * zoom).coerceIn(1f, 6f)) } }
                    .pointerInput(Unit) { detectTapGestures(onDoubleTap = { transform(size, it, Offset.Zero, if (scale > 1f) 1f else 2.5f) }) }
                    .graphicsLayer {
                        scaleX = scale
                        scaleY = scale
                        translationX = offset.x
                        translationY = offset.y
                    },
                contentScale = ContentScale.Fit,
            )
            FilledIconButton(
                onClick = close,
                modifier = Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(12.dp),
                shape = CircleShape,
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = Color.White.copy(alpha = 0.18f), contentColor = Color.White),
            ) { Icon(Icons.Outlined.Close, "关掉") }
        }
    }
}
