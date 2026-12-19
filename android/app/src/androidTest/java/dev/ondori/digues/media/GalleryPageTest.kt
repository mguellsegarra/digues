package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.ContentValues
import android.graphics.Bitmap
import android.os.Build
import android.provider.MediaStore
import org.junit.Assume.assumeTrue

class GalleryPageTest {
    @Test fun adjacentPagesKeepBothNewPhotosWithoutRepeats() = runBlocking {
        assumeTrue(Build.VERSION.SDK_INT >= 29 && InstrumentationRegistry.getArguments().getString("diguesGallery") == "true")
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val resolver = app.contentResolver
        val images = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val inserted = mutableListOf<android.net.Uri>()
        val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
        try {
            for (index in 1..2) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, "Gallery-$index.jpg")
                    put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val output = requireNotNull(resolver.insert(images, values))
                inserted.add(output)
                requireNotNull(resolver.openOutputStream(output)).use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it)) }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                check(resolver.update(output, values, null, null) == 1)
            }
            val first = app.library(pageSize = 1)
            val second = app.library(requireNotNull(first.next), pageSize = 1)
            val expected = inserted.reversed()
            assertEquals(expected, listOf(first.items.single().uri, second.items.single().uri))
            assertEquals(expected, app.library(pageSize = 2).items.map { it.uri })
            val avatar = app.avatarFile(43, expected.first())
            assertTrue(avatar.length() > 0)
            app.discardAttachment(44, avatar.path)
            assertTrue(avatar.exists())
            app.discardAttachment(43, avatar.path)
            assertFalse(avatar.exists())
        } finally {
            bitmap.recycle()
            for (uri in inserted) resolver.delete(uri, null, null)
        }
    }
}
