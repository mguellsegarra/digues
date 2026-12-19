package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.exifinterface.media.ExifInterface
import dev.ondori.digues.PickedFile
import dev.ondori.digues.domain.*
import java.io.File
import java.util.UUID

class PhotoExportTest {
    @Test fun mediaCopyDropsLocationAndCameraWhileTheOriginalIsUntouched() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File.createTempFile("photo-check-", ".jpg", app.cacheDir)
        try {
            val bitmap = Bitmap.createBitmap(640, 320, Bitmap.Config.ARGB_8888)
            bitmap.eraseColor(Color.rgb(132, 192, 212))
            writeJpeg(bitmap, file)
            bitmap.recycle()
            ExifInterface(file).apply {
                setLatLong(41.55, 2.71)
                setAttribute(ExifInterface.TAG_MAKE, "Camera Test")
                setAttribute(ExifInterface.TAG_ORIENTATION, "6")
                saveAttributes()
            }
            val item = LibraryItem.privateFile(file, "image/jpeg")
            val result = app.prepareMedia(942, item, UserOptions(), false)
            val photo = File(requireNotNull(result.file))
            try {
                assertNotEquals(file, photo)
                assertEquals("Image", result.viewtype)
                assertNull(ExifInterface(photo).latLong)
                assertNull(ExifInterface(photo).getAttribute(ExifInterface.TAG_MAKE))
                assertEquals(320, BitmapFactory.decodeFile(photo.path).width)
                assertNotNull(ExifInterface(file).latLong)
                val original = app.prepareMedia(942, item, UserOptions(), true)
                assertEquals(file.path, original.file)
                assertEquals("File", original.viewtype)
            } finally { photo.delete() }
        } finally { file.delete() }
        Unit
    }

    @Test fun rotationCropAdjustmentsAndPaintSurviveExport() {
        val bitmap = Bitmap.createBitmap(320, 640, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(Color.DKGRAY)
        val edit = PhotoEdit(turns = 1, flip = true, crop = Crop(.25f, 0f, .75f, 1f), brightness = .25f,
            marks = listOf(PhotoMark(PaintTool.Marker, Color.RED, listOf(ImagePoint(.25f,.5f), ImagePoint(.75f,.5f)))))
        val result = PhotoRenderer.render(bitmap, edit, emptyMap())
        assertEquals(320, result.width)
        assertEquals(320, result.height)
        assertTrue(Color.red(result.getPixel(10, 10)) > Color.red(Color.DKGRAY))
        val center = result.getPixel(160, 160)
        assertTrue(Color.red(center) > Color.green(center))
        result.recycle()
        bitmap.recycle()
    }

    @Test fun rotatedStickerAndFramedTextUseTheSameGeometryInPreviewAndExport() {
        val source = Bitmap.createBitmap(640, 480, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.DKGRAY) }
        val tile = Bitmap.createBitmap(80, 40, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.RED)
            android.graphics.Canvas(this).drawRect(40f, 0f, 80f, 40f, android.graphics.Paint().apply { color = Color.BLUE })
        }
        val mark = PhotoMark(PaintTool.Sticker, Color.WHITE, listOf(ImagePoint(.3f, .5f)),
            sticker = "two", weight = 1.5f, rotation = 90f)
        val label = PhotoMark(PaintTool.Text, Color.WHITE, listOf(ImagePoint(.7f, .4f)), "Girona\nAvui",
            font = MarkFont.Serif, framed = true)
        val edit = PhotoEdit(crop = Crop(.125f, .125f, .875f, .875f), marks = listOf(mark, label))
        val preview = Bitmap.createBitmap(640, 480, Bitmap.Config.ARGB_8888)
        PhotoRenderer.draw(android.graphics.Canvas(preview), source, 640f, 480f, edit, null, mapOf("two" to tile))
        val result = PhotoRenderer.render(source, edit, mapOf("two" to tile))
        assertEquals(480, result.width)
        assertEquals(360, result.height)
        assertEquals(Color.RED, result.getPixel(112, 120))
        assertEquals(Color.BLUE, result.getPixel(112, 240))
        assertEquals(Color.DKGRAY, result.getPixel(180, 180))
        assertTrue(Bitmap.createBitmap(preview, 80, 60, 480, 360).sameAs(result))
        val frame = IntArray(130 * 100)
        result.getPixels(frame, 0, 130, 300, 82, 130, 100)
        assertTrue(frame.count { it == Color.WHITE } > 100)
        assertTrue(frame.count { it == Color.BLACK } > 100)
        val flipped = PhotoRenderer.render(source, edit.mirror(), mapOf("two" to tile))
        assertEquals(Color.RED, flipped.getPixel(368, 120))
        assertEquals(Color.BLUE, flipped.getPixel(368, 240))
    }

    @Test fun longFramedLabelFitsInsideTheSelectedCrop() {
        val title = "Ens trobarem al pont de Pedra per veure l'última posta de sol abans de la tardor 🌇"
        val mark = PhotoMark(PaintTool.Text, Color.WHITE, listOf(ImagePoint(.5f, .5f)), title,
            font = MarkFont.Serif, framed = true)
        val crop = Crop(.125f, .1f, .875f, .9f)
        val captions = PhotoCaptions()
        val fitted = captions.fitted(mark, crop, 640f / 480)
        val label = captions[fitted]
        assertTrue(label.width(480 * fitted.scale) < 640 * crop.width)
        assertTrue(label.height(480 * fitted.scale) < 480 * crop.height)
        assertTrue(label.layout.lineCount > 1)
        assertEquals(title, label.layout.text)
        assertSame(label, captions[fitted.copy(rotation = 23f, weight = 1.4f)])
        val preview = Bitmap.createBitmap(640, 480, Bitmap.Config.ARGB_8888)
        val edit = PhotoEdit(crop = crop, marks = listOf(fitted))
        val source = Bitmap.createBitmap(640, 480, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.DKGRAY) }
        PhotoRenderer.draw(android.graphics.Canvas(preview), source, 640f, 480f, edit, null, emptyMap(), captions = captions)
        val result = PhotoRenderer.render(source, edit, emptyMap())
        assertTrue(Bitmap.createBitmap(preview, 80, 48, 480, 384).sameAs(result))
    }

    @Test fun rotatedCaptionsKeepGraphemesAndRemainInsideNarrowCrops() {
        val captions = PhotoCaptions()
        val crop = Crop(.22f, .32f, .68f, .4f)
        val titles = listOf("明日の九時にジローナ駅の二番線で待ち合わせましょう。".repeat(12),
            "👨‍👩‍👧‍👦🏳️‍🌈🧑🏽‍🤝‍🧑🏼".repeat(12), "a\u0308".repeat(254), "W".repeat(512),
            "😀\n\n","Un tren de tornada\nper travessar la plana\n")
        val aspect = .75f
        for (text in titles) for (angle in listOf(0f, 90f, -35f, 180f)) {
            val mark = PhotoMark(PaintTool.Text, Color.BLACK, listOf(ImagePoint(.3f, .72f)), text,
                framed = true, rotation = angle)
            val fitted = captions.fitted(mark, crop, aspect)
            val label = captions[fitted]
            val graphemes = android.icu.text.BreakIterator.getCharacterInstance().apply { setText(text) }
            for (index in 0 until label.layout.lineCount) assertTrue(graphemes.isBoundary(label.layout.getLineStart(index)))
            assertEquals(text, label.layout.text)
            val radians = Math.toRadians(angle.toDouble())
            val s = kotlin.math.abs(kotlin.math.sin(radians)).toFloat()
            val c = kotlin.math.abs(kotlin.math.cos(radians)).toFloat()
            val maxDx = (label.width(fitted.scale) * c + label.height(fitted.scale) * s) / 2f
            val maxDy = (label.width(fitted.scale) * s + label.height(fitted.scale) * c) * aspect / 2f
            val center = fitted.points.single()
            assertTrue(center.x - maxDx >= crop.left && center.x + maxDx <= crop.right)
            assertTrue(center.y - maxDy >= crop.top && center.y + maxDy <= crop.bottom)
            assertEquals(fitted.scale, fitted.positioned(center, 1f, 90f).scale, .000001f)
        }
    }

    @Test fun memoryPressureOnlyPrunesHistoryAndNeverReplacesVisibleStickers() {
        fun tile(color: Int) = Bitmap.createBitmap(24, 24, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
        val red = tile(Color.RED)
        val state = dev.ondori.digues.ui.EditorState(24L, red.allocationByteCount * 2L)
        assertTrue(state.addSticker("red", red))
        assertTrue(state.addSticker("red", red))
        assertTrue(state.addSticker("green", tile(Color.GREEN)))
        val before = state.edit
        assertFalse(state.addSticker("blue", tile(Color.BLUE)))
        assertSame(before, state.edit)
        assertSame(red, state.assets["red"])
        state.commit(state.edit.without(2))
        assertTrue(state.addSticker("blue", tile(Color.BLUE)))
        assertEquals(setOf("red", "blue"), state.assets.keys)
        state.undo()
        state.undo()
        assertEquals(listOf("red", "red"), state.edit.marks.map { it.sticker })
        state.redo()
        assertTrue(state.edit.marks.all { state.assets.containsKey(it.sticker) })
        assertTrue(state.following.isEmpty())
    }

    @Test fun cancellationDuringDispatcherHandoffDiscardsOnlyTheNewExport() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val account = Long.MAX_VALUE - android.os.SystemClock.elapsedRealtimeNanos()
        val input = app.outgoing(account, "jpg")
        val dir = requireNotNull(input.parentFile)
        val callbacks = kotlinx.coroutines.channels.Channel<Runnable>(kotlinx.coroutines.channels.Channel.UNLIMITED)
        val caller = object : CoroutineDispatcher() {
            override fun dispatch(context: kotlin.coroutines.CoroutineContext, block: Runnable) {
                callbacks.trySend(block).getOrThrow()
            }
        }
        try {
            val bitmap = Bitmap.createBitmap(20, 20, Bitmap.Config.ARGB_8888)
            writeJpeg(bitmap, input)
            bitmap.recycle()
            val export = async(caller, start = CoroutineStart.UNDISPATCHED) {
                PhotoRenderer.export(app, account, input.path, PhotoEdit(), emptyMap())
            }
            val resume = withTimeout(10_000) { callbacks.receive() }
            val finished = requireNotNull(dir.listFiles()).size
            export.cancel()
            resume.run()
            withTimeout(10_000) {
                while (!export.isCompleted) callbacks.receive().run()
                export.join()
            }
            assertEquals(2, finished)
            assertTrue(export.isCancelled)
            assertEquals(listOf(input), requireNotNull(dir.listFiles()).toList())
        } finally {
            callbacks.close()
            input.delete()
            dir.delete()
        }
        Unit
    }

    @Test fun previewLeavesNoWallpaperFileAndApplyWritesAnOrientedJpegWithoutMetadata() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val root = File(app.cacheDir, "wall-test-" + UUID.randomUUID()).apply { mkdir() }
        val cache = File(root, "preview").apply { mkdir() }
        val prefs = File(root, "prefs").apply { mkdir() }
        val original = File(root, "portrait.jpg")
        try {
            Bitmap.createBitmap(3120, 1560, Bitmap.Config.ARGB_8888).apply {
                eraseColor(Color.rgb(211, 190, 210))
                writeJpeg(this, original)
                recycle()
            }
            ExifInterface(original).apply {
                setLatLong(41.55, 2.71)
                setAttribute(ExifInterface.TAG_MAKE, "Camera Test")
                setAttribute(ExifInterface.TAG_ORIENTATION, "6")
                saveAttributes()
            }
            val draft = original.inputStream().use { WallpaperDraft.read(it, cache, prefs, 830) }
            val preview = draft.preview(true)
            val photo = File(requireNotNull(preview.image))
            assertTrue(preview.dimmed)
            assertEquals(1024, draft.image(false).width)
            assertEquals(2048, draft.image(false).height)
            assertEquals(File(prefs, "wallpapers/830"), photo.parentFile)
            assertFalse(photo.exists())
            assertTrue(requireNotNull(cache.listFiles()).isEmpty())
            assertTrue(requireNotNull(prefs.listFiles()).isEmpty())
            draft.persist()
            assertTrue(photo.isFile)
            assertNull(ExifInterface(photo).latLong)
            assertNull(ExifInterface(photo).getAttribute(ExifInterface.TAG_MAKE))
            assertEquals(0, ExifInterface(photo).rotationDegrees)
            val image = BitmapFactory.decodeFile(photo.path)
            assertEquals(1024, image.width)
            assertEquals(2048, image.height)
            image.recycle()
            assertNotNull(ExifInterface(original).latLong)
            draft.discard()
            assertFalse(photo.exists())
            val failed = runCatching { WallpaperDraft.read(byteArrayOf(1, 2, 3).inputStream(), cache, prefs, 830) }
            assertTrue(failed.isFailure)
            assertTrue(requireNotNull(cache.listFiles()).isEmpty())
        } finally { root.deleteRecursively() }
        Unit
    }
}
