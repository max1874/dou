package com.max1874.dou

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.ThumbnailUtils
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import java.io.ByteArrayOutputStream

/**
 * Something pasted, inserted by the keyboard or added with the + into the composer, sent with the words as its bytes: Dou runs on
 * the primary Mac, where a phone's content address names nothing (2026-11-30: a pasted image arrived as its path). A
 * picture carries its [preview]; anything else is a file Dou reads.
 */
class Attachment(val name: String, val data: ByteArray, val preview: ImageBitmap?) {
    companion object {
        /** Reads [uri] off the main thread. [type] is what the clip said it holds, for a provider that does not say. */
        fun read(resolver: ContentResolver, uri: Uri, type: String?): Attachment = try {
            val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: uri.lastPathSegment ?: "文件"
            val picture = (resolver.getType(uri) ?: type)?.startsWith("image/") == true
            (if (picture) runCatching { picture(resolver, uri, name) }.getOrNull() else null)
                ?: Attachment(name, resolver.openInputStream(uri)!!.use { it.readBytes() }, null)
        } catch (error: Exception) {
            throw DouError("没能读出这份内容。")
        }

        /**
         * Redrawn as a JPEG at most 2048 px on its long side, the size the service keeps (docs/apps.md), so a 50-megapixel
         * photo or a PNG screenshot arrives as one it accepts and fits a relay frame.
         */
        private fun picture(resolver: ContentResolver, uri: Uri, name: String): Attachment {
            val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
                // Software, so it can be encoded and cropped below.
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val long = maxOf(info.size.width, info.size.height)
                if (long > 2048) decoder.setTargetSize(info.size.width * 2048 / long, info.size.height * 2048 / long)
            }
            val jpeg = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
            return Attachment(name, jpeg, ThumbnailUtils.extractThumbnail(bitmap, 168, 168).asImageBitmap())
        }
    }
}
