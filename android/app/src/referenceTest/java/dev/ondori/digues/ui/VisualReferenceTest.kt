package dev.ondori.digues.ui

import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import dev.ondori.digues.reference.ReferenceStatus
import dev.ondori.digues.reference.ReferenceChips
import dev.ondori.digues.R
import kotlin.math.ceil
import android.view.View
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import dev.ondori.digues.reference.ReferencePinch
import dev.ondori.digues.reference.TableColumnBalancer
import dev.ondori.digues.domain.CellWidth
import dev.ondori.digues.domain.tableWidths
import dev.ondori.digues.reference.VideoForwardDrawable
import dev.ondori.digues.reference.ReferenceTrack
import android.view.MotionEvent
import androidx.test.platform.app.InstrumentationRegistry
import dev.ondori.digues.reference.ReferenceBlur
import dev.ondori.digues.reference.ReferenceGallery
import dev.ondori.digues.domain.AttachmentStrip
import dev.ondori.digues.reference.ReferenceFolders
import dev.ondori.digues.domain.FolderMotion
import dev.ondori.digues.domain.FolderStrip
import dev.ondori.digues.reference.ReferenceClipping
import dev.ondori.digues.reference.ReferenceArrival
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.asAndroidPath
import dev.ondori.digues.reference.CubicBezierInterpolator
import dev.ondori.digues.reference.ReferenceBubble
import dev.ondori.digues.reference.ReferenceWave
import dev.ondori.digues.reference.ReferenceVoice
import dev.ondori.digues.reference.ReferencePlay
import dev.ondori.digues.domain.VoiceWindow
import dev.ondori.digues.domain.VoiceTrim
import dev.ondori.digues.domain.VoiceTarget
import kotlin.math.abs
import kotlin.math.roundToInt
import org.junit.Assert.*
import org.junit.Test

class VisualReferenceTest {
    @Test fun popupWindowAndReactionMaskMatchEachFrameOfTheAndroidAnimation() {
        val ctx = InstrumentationRegistry.getInstrumentation().context
        val frames = android.view.animation.Transformation()
        val matrix = FloatArray(9)
        val reveal = android.view.animation.OvershootInterpolator(.5f)
        for (rate in listOf(60, 120)) {
            val window = android.view.animation.AnimationUtils.loadAnimation(ctx, dev.ondori.digues.test.R.anim.reference_popup)
            window.initialize(525, 1250, 1080, 2424)
            window.startTime = 0L
            for (i in 0..(rate / 4)) {
                val millis = (i * 1000f / rate).roundToInt()
                frames.clear()
                window.getTransformation(millis.toLong(), frames)
                frames.matrix.getValues(matrix)
                val tag = "rate=$rate frame=$i"
                val alpha = PopupMotion.alpha(millis.toFloat())
                val scale = PopupMotion.scale(millis.toFloat())
                assertEquals(tag, frames.alpha, alpha, .000001f)
                assertEquals(tag, matrix[android.graphics.Matrix.MSCALE_X], scale, .000001f)
                assertEquals(tag, matrix[android.graphics.Matrix.MSCALE_Y], scale, .000001f)
                assertEquals(tag, matrix[android.graphics.Matrix.MTRANS_X], 525 * (1f - scale), .001f)
                assertEquals(tag, matrix[android.graphics.Matrix.MTRANS_Y], 1250 * (1f - scale), .001f)
                val target = reveal.getInterpolation(millis / 250f)
                val p = PopupMotion.reactions(millis.toFloat())
                assertEquals(tag, target, p, .000001f)
                val edge = dev.ondori.digues.reference.ReferenceReactions.left(target).coerceAtLeast(0f)
                assertEquals(tag, edge * 798, PopupMotion.left(p) * 798, .001f)
            }
        }
    }

    @Test fun scanApertureMatchesTheNativeCornersAtEveryPhase() {
        val reference = dev.ondori.digues.reference.ReferenceScan()
        var mismatches = 0
        for ((width, height) in listOf(360 to 880, 501 to 350, 720 to 1280, 1080 to 2424)) {
            val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val expected = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val a = Canvas(actual)
            val e = Canvas(expected)
            for (scale in listOf(1f, 1.5f, 2.625f, 3f)) {
                val frame = ScanFrame(scale)
                for (value in listOf(0f, .036f, .17f, .39f, .5f, .67f, .87f, .991f, 1.013f, 1f)) {
                    actual.eraseColor(0)
                    expected.eraseColor(0)
                    reference.draw(e, scale, value)
                    frame.draw(a, width, height, value)
                    if (!actual.sameAs(expected)) mismatches++
                }
            }
            actual.recycle()
            expected.recycle()
        }
        assertEquals(0, mismatches)
    }

    @Test fun folderWidthsAndBadgePaddingFollowNativeRounding() {
        val reference = ReferenceFolders()
        for (density in listOf(1f, 1.5f, 2f, 2.625f, 3f, 3.5f, 4f)) {
            for (title in listOf(0, 7, 54, 91, 128, 317)) for (badge in listOf(0, 7, 11, 23, 54, 72)) {
                val strip = FolderStrip.measure(1, density, listOf(title), title, listOf(badge))
                assertEquals(reference.width(title, badge, density), strip.slots.single().width)
            }
        }
    }

    @Test fun folderSwipeTimingTracksDistanceSpeedAndRefreshRate() {
        val reference = ReferenceFolders()
        for (width in listOf(720, 981, 1080, 1179, 1440)) for (velocity in listOf(-5000f, -2500f, 0f, .5f, 1351f, 3500f, 8100f)) {
            for (offset in listOf(0f, .08f, .333f, .5f, .618f, .99f, 1f)) {
                val remaining = width * offset
                val duration = reference.duration(width, remaining, velocity)
                assertEquals(duration, FolderMotion.snapDuration(width, -remaining, velocity))
                for (hz in listOf(60, 120)) {
                    val frames = kotlin.math.ceil(duration * hz / 1000f).toInt()
                    for (frame in 0..frames) {
                        val t = (frame * 1000f / hz / duration).coerceIn(0f, 1f)
                        assertEquals(reference.ease(t), FolderMotion.ease(t), 1e-6f)
                    }
                }
            }
        }
    }

    @Test fun blurPreservesRadiusWhenTheInputSizeIsRounded() {
        for (dp in listOf(6f, 8f, 11f, 40f)) for (density in listOf(1f, 1.5f, 2f, 2.625f, 3f, 3.5f, 4f)) {
            for (px in listOf(44, 46, 147, 261, 537, 811, 1061)) {
                val scale = px.toFloat() / Math.round(px / 4f)
                assertEquals(ReferenceBlur.downscaleRadius(dp * density, scale), scaledBlurRadius(dp * density, scale), 0f)
            }
        }
    }

    @Test fun incomingAndOutgoingContoursMatchEveryPixelForTextAlbumsAndGroups() {
        val reference = ReferenceBubble()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xffa9309a.toInt() }
        var cases = 0
        for (scale in listOf(1f, 1.5f, 2f, 2.625f, 3f, 3.5f, 4f)) for (dp in listOf(33, 72)) {
            val width = (198f * scale).roundToInt()
            val height = (dp * scale).roundToInt()
            val a = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val b = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            for (flags in 0..15) for (radius in listOf(0f, 2f, 6f, 12f, 17f)) {
                val mine = flags and 1 != 0
                val above = flags and 2 != 0
                val below = flags and 4 != 0
                val media = flags and 8 != 0
                val source = reference.render(width, height, scale, radius, mine, above, below, media)
                val result = BubbleShape(mine, above, below, radius, media)
                    .contour(Size(width.toFloat(), height.toFloat()), scale)
                a.eraseColor(0)
                b.eraseColor(0)
                Canvas(a).drawPath(source, paint)
                Canvas(b).drawPath(result.asAndroidPath(), paint)
                assertTrue("scale=$scale height=$dp radius=$radius flags=$flags", a.sameAs(b))
                cases++
            }
            a.recycle()
            b.recycle()
        }
        assertEquals(1120, cases)
    }

    @Test fun voiceSamplesAndEntranceMatchDownToTheRoundedTips() {
        val reference = ReferenceWave()
        val samples = List(128) { (it * 17 + it / 7) % 32 }
        val packed = ByteArray(samples.size * 5 / 8)
        samples.forEachIndexed { index, value ->
            val start = index * 5
            val offset = start % 8
            val remaining = (offset + 5 - 8).coerceAtLeast(0)
            val byte = start / 8
            packed[byte] = (packed[byte].toInt() or ((value ushr remaining) shl offset)).toByte()
            if (remaining > 0) packed[byte + 1] = (value and ((1 shl remaining) - 1)).toByte()
        }
        val peaks = samples.map { it / 31f }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val actual = androidx.compose.ui.graphics.Path()
        for (scale in listOf(1f, 1.5f, 2.625f, 3f, 4f)) for (dp in listOf(60, 173, 384, 490)) {
            val width = (dp * scale).roundToInt()
            val height = (31 * scale).roundToInt()
            val a = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val b = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val bars = width / (scale * 3)
            val heights = WaveBars.calculateHeights(peaks, bars.toInt())
            for (frame in 0..36) {
                val fraction = EaseOut.transform(frame / 36f)
                a.eraseColor(0)
                b.eraseColor(0)
                Canvas(a).drawPath(reference.render(packed, width, height, scale, fraction), paint)
                WaveBars.path(actual, heights, scale, height, fraction, bars)
                Canvas(b).drawPath(actual.asAndroidPath(), paint)
                assertTrue("scale=$scale width=$dp frame=$frame", a.sameAs(b))
            }
            a.recycle()
            b.recycle()
        }
    }

    @Test fun comparePhotoPositionClippingAndEachCornerDuringOpenAndDismiss() {
        val page = Size(1080f, 2424f)
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val original = ReferenceClipping(context)
        val ease = AccelerateDecelerateInterpolator()
        val bounds = RectF()
        fun exact(size: Int) = View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.EXACTLY)
        for (ratio in listOf(.5f, 1f, 4f / 3, 2f)) for (mask in listOf(0, 3, 6, 9, 15)) {
            val tile = Rect(36f, 1000f, 516f, 1360f)
            val visible = tile.copy(top = 1031f, bottom = 1340f)
            val motion = ViewerMotion(tile, visible, page, ratio, mask, 34f)
            val width = maxOf(480, (360 * ratio).roundToInt())
            val height = maxOf(360, (480 / ratio).roundToInt())
            original.measure(exact(width), exact(height))
            val scale = minOf(page.width / width, page.height / height)
            val horizontal = (width - 480) / 2f
            val vertical = (height - 360) / 2f
            val tileValues = floatArrayOf(1f, 1f, 36 - horizontal, 1000 - vertical,
                horizontal, vertical + 31, vertical + 20, 0f, 0f, 0f, 0f, vertical, horizontal)
            for (i in 0..3) if (mask and (1 shl i) != 0) tileValues[i + 7] = 34f
            for (closing in listOf(false, true)) for (hz in listOf(60, 120)) {
                val dy = if (closing) -302f else 0f
                val fullValues = FloatArray(13)
                fullValues[0] = scale
                fullValues[1] = scale
                fullValues[2] = (page.width - width * scale) / 2
                fullValues[3] = (page.height - height * scale) / 2 + dy
                val values = if (closing) arrayOf(fullValues, tileValues) else arrayOf(tileValues, fullValues)
                original.setAnimationValues(values, !closing, false)
                val frames = ViewerDuration * hz / 1000
                for (i in 0..frames) {
                    val t = i.toFloat() / frames
                    original.animationProgress = ease.getInterpolation(t)
                    original.getClippedVisibleRect(bounds)
                    motion.update(ViewerEase.transform(t), dy, closing)
                    val at = "ratio=$ratio mask=$mask closing=$closing hz=$hz frame=$i"
                    assertEquals(at, original.scaleX, motion.scale, .00001f)
                    assertEquals(at, bounds.left, motion.clip.left, .001f)
                    assertEquals(at, bounds.right, motion.clip.right, .001f)
                    assertEquals(at, bounds.top, motion.clip.top, .001f)
                    assertEquals(at, bounds.bottom, motion.clip.bottom, .001f)
                    for (n in 0..3) assertEquals(at, original.radius[n] * original.scaleX, motion.radii[n * 2], .001f)
                }
            }
        }
    }

    @Test fun compareEachAxisScaleAndTimeFadeDuringSend() {
        val reference = ReferenceArrival()
        assertEquals(ReferenceArrival.ChatListItemAnimator.DEFAULT_DURATION, MessageDuration.toLong())
        for (rate in listOf(60, 120)) for (size in listOf(12, 16, 20, 30)) {
            val scale = 18f / size
            val frames = rate * MessageDuration / 1000
            for (i in 0..frames) {
                val t = i.toFloat() / frames
                val expected = reference.sample(t, scale)
                val frame = ArrivalFrame(t)
                val actual = floatArrayOf(frame.y, frame.x, frame.alpha, frame.textScale(scale))
                assertArrayEquals("rate=$rate size=$size frame=$i", expected, actual, .000001f)
                assertEquals(928f * (1f - expected[0]), frame.shift(928f), .001f)
            }
        }
    }

    @Test fun compareEachFrameIncludingOvershootEndpointsAndFractionalFrames() {
        val curves = listOf(
            CubicBezierInterpolator.DEFAULT to DefaultEase,
            CubicBezierInterpolator.EASE_OUT_QUINT to EaseOut,
            CubicBezierInterpolator.EASE_BOTH to EaseBoth,
            CubicBezierInterpolator.EASE_OUT_BACK to EaseBack,
            CubicBezierInterpolator(.19919472913616398, .010644531250000006, .27920937042459737, .91025390625) to MessageEase,
            CubicBezierInterpolator(.33, 0.0, 0.0, 1.0) to WallpaperEase,
            AccelerateDecelerateInterpolator() to ViewerEase,
            DecelerateInterpolator() to PollEase,
            DecelerateInterpolator(1.5f) to ZoomEase
        )
        for ((reference, actual) in curves) for (hz in listOf(60, 120)) for (duration in listOf(150, 190, 200, 225, 250, 300, 380, 500)) {
            val frames = kotlin.math.ceil(duration * hz / 1000.0).toInt()
            for (i in 0..frames) {
                val t = (i * 1000f / hz / duration).coerceIn(0f, 1f)
                val delta = abs(reference.getInterpolation(t) - actual.transform(t))
                assertTrue("$hz Hz at $i / $frames, t=$t, delta=$delta", delta <= 0.000001f)
            }
        }
    }

    @Test fun compareRenderedPhotoPixelsFromCroppedTileToFullScreenAndBack() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val fixture = instrumentation.context.resources.openRawResource(dev.ondori.digues.test.R.raw.reference_photo)
            .use(android.graphics.BitmapFactory::decodeStream)
        val width = 1080
        val height = 2424
        val reference = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val before = Canvas(reference)
        val after = Canvas(actual)
        val frame = ReferenceClipping(context).apply { bind(fixture) }
        val rate = 120
        val count = ViewerDuration * rate / 1000
        val left = IntArray(width)
        val right = IntArray(width)
        val ease = AccelerateDecelerateInterpolator()
        var compared = 0
        var mismatched = 0
        val cases = StringBuilder()
        var differences = 0L
        var worst = 0
        val samples = listOf(0, 4, 8, 12, 16, 20, 24)
        val proof = Bitmap.createBitmap(2 * 270, samples.size * 246, Bitmap.Config.ARGB_8888)
        val proofCanvas = Canvas(proof)
        val brush = Paint(Paint.FILTER_BITMAP_FLAG)
        try {
            for ((w, h) in listOf(480 to 360, 480 to 300, 400 to 360)) {
                val ratio = 4f / 3f
                val mWidth = maxOf(w, (h * ratio).roundToInt())
                val mHeight = maxOf(h, (w / ratio).roundToInt())
                val tile = Rect(36f, 1040f, 36f + w, 1040f + h)
                val visible = tile.copy(top = 1059f)
                val motion = ViewerMotion(tile, visible, Size(width.toFloat(), height.toFloat()), ratio, 9, 34f)
                val x = (mWidth - w) * .5f
                val y = (mHeight - h) * .5f
                frame.measure(View.MeasureSpec.makeMeasureSpec(mWidth, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(mHeight, View.MeasureSpec.EXACTLY))
                frame.layout(0, 0, mWidth, mHeight)
                val tileValues = floatArrayOf(1f, 1f, tile.left - x, tile.top - y, x, y + 19, y,
                    34f, 0f, 0f, 34f, y, x)
                val fullValues = FloatArray(13)
                fullValues[0] = width.toFloat() / mWidth
                fullValues[1] = fullValues[0]
                for (closing in listOf(false, true)) {
                    val drag = if (closing) -302f else 0f
                    fullValues[3] = (height - mHeight * fullValues[1]) / 2f + drag
                    val frames = if (closing) arrayOf(fullValues, tileValues) else arrayOf(tileValues, fullValues)
                    frame.setAnimationValues(frames, !closing, false)
                    for (n in 0..count) {
                        val t = n.toFloat() / count
                        motion.update(ViewerEase.transform(t), drag, closing)
                        reference.eraseColor(0xff171319.toInt())
                        actual.eraseColor(0xff171319.toInt())
                        frame.animationProgress = ease.getInterpolation(t)
                        val save = before.save()
                        before.translate(frame.translationX, frame.translationY)
                        before.scale(frame.scaleX, frame.scaleY)
                        frame.onDraw(before)
                        before.restoreToCount(save)
                        motion.draw(after, fixture)
                        if (!closing && w == 400 && n in samples) {
                            val top = samples.indexOf(n) * 246
                            val crop = android.graphics.Rect(0, 720, width, 1704)
                            proofCanvas.drawBitmap(reference, crop, android.graphics.Rect(0, top, 270, top + 246), brush)
                            proofCanvas.drawBitmap(actual, crop, android.graphics.Rect(270, top, 540, top + 246), brush)
                        }
                        compared++
                        if (reference.sameAs(actual)) continue
                        mismatched++
                        cases.append(" $w/$h/$closing/$n")
                        var changed = 0
                        for (row in 0 until height) {
                            reference.getPixels(left, 0, width, 0, row, width, 1)
                            actual.getPixels(right, 0, width, 0, row, width, 1)
                            if (left.contentEquals(right)) continue
                            for (column in left.indices) if (left[column] != right[column]) changed++
                        }
                        differences += changed
                        worst = maxOf(worst, changed)
                    }
                }
            }
            java.io.File(context.cacheDir, "reference-viewer.png").outputStream().use {
                check(proof.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
        } finally {
            actual.recycle()
            reference.recycle()
            fixture.recycle()
            proof.recycle()
        }
        assertEquals(150, compared)
        assertEquals("$mismatched/$compared frames differed, worst=$worst pixels$cases", 0L, differences)
    }

    @Test fun pinchTracksTheOriginalAnchorInPortraitLandscapeAndSplitScreen() {
        for (size in listOf(Size(1080f, 2424f), Size(2424f, 1080f), Size(893f, 1153f))) {
            val reference = ReferencePinch(size.width.toInt(), size.height.toInt())
            val anchors = listOf(Offset(36.75f, 282f), Offset(size.width * .74f, size.height * .58f))
            for (touch in anchors) for (initial in listOf(1f, 1.75f)) {
                val start = if (initial == 1f) Offset.Zero else Offset(-135f, 62.75f)
                for (i in 0..30) {
                    val scale = .8f + i / 30f * 2.45f
                    val expected = reference.translation(touch.x, touch.y, start.x, start.y, scale, initial)
                    val actual = pinchOffset(touch, size, start, scale / initial)
                    assertArrayEquals("size=$size center=$touch scale=$scale from=$initial", expected,
                        floatArrayOf(actual.x, actual.y), 0f)
                }
            }
        }
    }

    @Test fun compareEachFrameOfDoubleTapForwardAndBack() {
        for ((w, h) in listOf(1080 to 2424, 2424 to 1080)) {
            val expected = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val actual = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val ref = VideoForwardDrawable.create(2.625f).apply { setBounds(0, 0, w, h) }
            try {
                for (left in listOf(true, false)) {
                    val frames = SkipFrames(left, 2.625f, w, h)
                    for (i in 0..96) {
                        val phase = i / 96f
                        expected.eraseColor(0)
                        actual.eraseColor(0)
                        ref.render(Canvas(expected), left, phase)
                        frames.draw(Canvas(actual), phase, "10 seconds")
                        assertTrue("size=$w x $h left=$left step=$i", expected.sameAs(actual))
                    }
                }
            } finally {
                expected.recycle()
                actual.recycle()
            }
        }
    }

    @Test fun compareThumbHitBoxAndDragUsingOriginalSeekBarCode() {
        for (density in listOf(1f, 2.625f, 3f)) {
            val h = (48 * density).roundToInt()
            for (w in listOf(326, 534, 841)) {
                val track = VideoTrackGeometry(w, h, density)
                for (p in listOf(0f, .19f, .47f, .98f, 1f)) {
                    for (step in 0..40) {
                        val ref = ReferenceTrack(w, h, density, p)
                        val down = w * (step / 40f)
                        assertEquals(track.range, ref.range)
                        val got = track.down(p, down)
                        val original = ref.read(MotionEvent.ACTION_DOWN, down)
                        if (original < 0f) {
                            // The upstream right end can wrap below zero. We deliberately clamp it to the last frame.
                            assertEquals(1f, got, 0f)
                            continue
                        }
                        assertEquals(original, got, 1f / track.range)
                        for (move in listOf(0f, 26.5f, down, w * .62f, w.toFloat()))
                            assertEquals(ref.read(MotionEvent.ACTION_MOVE, move), track.move(move), 0f)
                    }
                }
            }
        }
    }

    @Test fun galleryTabEntranceAndPhotoScaleFollowTheOriginalAnimators() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val native = AccelerateDecelerateInterpolator()
        for (hz in listOf(60, 120)) {
            for (index in 0..8) for (frame in 0..kotlin.math.ceil(.42 * hz).toInt()) {
                val p = ((frame * 1000f / hz - 20f) / 400f).coerceIn(0f, 1f)
                val original = ReferenceGallery.entrance(index, 400f * native.getInterpolation(p))
                val time = 400f * ViewerEase.transform(p)
                assertEquals(original[0], attachmentScale(time, index), .000001f)
                assertEquals(original[1], attachmentAlpha(time, index), .000001f)
            }
        }
        instrumentation.runOnMainSync {
            val tile = View(instrumentation.targetContext)
            for (hz in listOf(60, 120)) for (select in listOf(true, false)) {
                val start = if (select) 1f else PickedScale
                val end = if (select) PickedScale else 1f
                tile.scaleX = start
                val animator = ReferenceGallery.tile(tile, select)
                for (frame in 0..hz / 5) {
                    val p = 5f * frame / hz
                    animator.setCurrentFraction(p)
                    assertEquals(tile.scaleX, start + ViewerEase.transform(p) * (end - start), .000001f)
                }
            }
        }
    }

    @Test fun attachmentStripSpreadsOriginalTabWidthsAndKeepsMinimumHitTargets() {
        for (scale in listOf(1f, 1.5f, 2.625f, 3f, 3.5f, 4f)) {
            for (pixels in 0..450) {
                val strip = AttachmentStrip(listOf(pixels, pixels), scale, 1)
                val min = kotlin.math.ceil(48f * scale).toInt()
                val native = ReferenceGallery.width(scale, pixels.toFloat()).toInt()
                assertEquals("density=$scale label=$pixels", maxOf(min, native), strip.widths[0])
            }
        }
    }

    @Test fun gallerySelectionDigitsAndArcsMatchEveryPixelThroughBothAnimationPhases() {
        val original = ReferenceGallery()
        for (density in listOf(1f, 1.5f, 2.625f, 3f, 3.5f, 4f)) {
            val check = SelectionCheck(density, dialog = false)
            val actual = Bitmap.createBitmap(check.pixels, check.pixels, Bitmap.Config.ARGB_8888)
            val expected = Bitmap.createBitmap(check.pixels, check.pixels, Bitmap.Config.ARGB_8888)
            val referenceCanvas = Canvas(expected)
            val canvas = Canvas(actual)
            for (dark in listOf(false, true)) {
                val surface = if (dark) 0xFF221821.toInt() else android.graphics.Color.WHITE
                val tint = if (dark) 0xFFD860C4.toInt() else 0xFFA9309A.toInt()
                for (number in listOf("1", "2", "7", "12", "85", "103", "1004")) {
                    for (hz in listOf(60, 120)) for (frame in 0..hz / 5) {
                        val t = 5f * frame / hz
                        val backdrop = 0xFF455479.toInt()
                        expected.eraseColor(backdrop)
                        actual.eraseColor(backdrop)
                        original.draw(referenceCanvas, density, CubicBezierInterpolator.EASE_OUT.getInterpolation(t), number, tint, surface)
                        check.draw(canvas, tickEasing.transform(t), number, tint, surface)
                        assertTrue("density=$density dark=$dark number=$number frame=$frame hz=$hz", expected.sameAs(actual))
                    }
                }
            }
            actual.recycle()
            expected.recycle()
        }
    }

    @Test fun headingMenuOpensClosesAndReversesOnTheSameFrames() {
        for (rate in listOf(60, 120)) for (opening in listOf(false, true)) {
            for (start in listOf(0f, .37f, .59f, 1f, 1.01f)) for (i in 0..rate) {
                val ms = 1000f * i / rate
                val expected = dev.ondori.digues.reference.ReferenceTitleMenu.frame(ms / 1000, opening, start)
                val frame = TitleMenuMotion.frame(ms, opening, start)
                assertArrayEquals("${rate}Hz / $i / $opening / $start", expected,
                    floatArrayOf(frame.width, frame.height, frame.alpha), 0f)
            }
        }
    }

    @Test fun selectedChatArcAndTickMatchEveryFrame() {
        val original = ReferenceGallery()
        for (density in listOf(1f, 1.5f, 2.625f, 3f, 3.5f, 4f)) {
            val check = SelectionCheck(density, dialog = true)
            val actual = Bitmap.createBitmap(check.pixels, check.pixels, Bitmap.Config.ARGB_8888)
            val expected = Bitmap.createBitmap(check.pixels, check.pixels, Bitmap.Config.ARGB_8888)
            val referenceCanvas = Canvas(expected)
            val canvas = Canvas(actual)
            for (dark in listOf(false, true)) {
                val surface = if (dark) 0xFF221821.toInt() else android.graphics.Color.WHITE
                val tint = if (dark) 0xFFD860C4.toInt() else 0xFFA9309A.toInt()
                for (hz in listOf(60, 120)) for (frame in 0..hz / 5) {
                    val t = 5f * frame / hz
                    val backdrop = 0xFF455479.toInt()
                    expected.eraseColor(backdrop)
                    actual.eraseColor(backdrop)
                    original.draw(referenceCanvas, density, CubicBezierInterpolator.EASE_OUT.getInterpolation(t), null, tint, surface)
                    check.draw(canvas, tickEasing.transform(t), "", tint, surface)
                    assertTrue("density=$density dark=$dark frame=$frame hz=$hz", expected.sameAs(actual))
                }
            }
            actual.recycle()
            expected.recycle()
        }
    }

    @Test fun tableWidthMatchesOriginalWrapThresholds() {
        val random = kotlin.random.Random(482)
        for (columns in 1..16) {
            val cells = List(columns * 8) { i ->
                val width = random.nextInt(0, 960)
                CellWidth(i % columns, random.nextInt(12, 72), random.nextInt(0, width + 1),
                    width, width + random.nextInt(0, 75) * .125f)
            }
            val upstream = cells.map { cell ->
                TableColumnBalancer.Cell().apply {
                    column = cell.column
                    span = 1
                    padding = cell.padding
                    minWidth = cell.minimum
                    maxWidth = cell.natural
                    paragraphs = floatArrayOf(cell.desired)
                }
            }
            for (room in 120..(columns * 990) step 17) {
                val expected = TableColumnBalancer.compute(upstream, columns, room, 36)
                assertArrayEquals("columns=$columns width=$room", expected, tableWidths(cells, columns, room, 36))
            }
        }
    }

    @Test fun compareRenderedClockHandsAndCheckmarkTransitionsFrameByFrame() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val scale = ctx.resources.displayMetrics.density
        val density = Density(scale)
        val render = CanvasDrawScope()
        val tone = 0xffc7ffa0.toInt()
        val gaps = mutableMapOf<String, Int>()
        val frames = mutableMapOf<String, Int>()
        val samples = listOf(0, 3, 6, 9, 12, 15, 18, 21, 24, 27)
        val proof = Bitmap.createBitmap(640, 54 * samples.size, Bitmap.Config.ARGB_8888)
        val summary = Canvas(proof)
        for (kind in 0..3) {
            val label = listOf("clock", "chat list", "text", "media")[kind]
            val bubble = kind > 1
            val media = kind == 3
            val width = if (kind == 0) ceil(12f * scale).toInt() else ((if (bubble) 16.5f else 19.5f) * scale).roundToInt()
            val height = if (kind == 0) width else (14f * scale).roundToInt()
            val side = Size(width.toFloat(), height.toFloat())
            val before = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val left = Canvas(before)
            val right = androidx.compose.ui.graphics.Canvas(actual.asImageBitmap())
            fun icon(id: Int) = requireNotNull(ctx.getDrawable(id)).mutate() as android.graphics.drawable.BitmapDrawable
            val full = icon(if (bubble) R.drawable.msg_check_s else R.drawable.list_check)
            val partial = icon(when {
                !bubble -> R.drawable.list_halfcheck
                media -> R.drawable.msg_halfcheck_s
                else -> R.drawable.msg_halfcheck
            })
            val tint = DeliveryPaint(Color(tone))
            val check = full.bitmap.asImageBitmap()
            val half = partial.bitmap.asImageBitmap()
            val positions = CheckPositions.at(scale, bubble, media)
            val reference = ReferenceStatus(scale, width, height, tone, full, partial, media)
            val l = IntArray(width * height)
            val r = IntArray(width * height)
            fun compare(frame: Int, stage: String) {
                val key = "$label $stage"
                frames[key] = (frames[key] ?: 0) + 1
                before.getPixels(l, 0, width, 0, 0, width, height)
                actual.getPixels(r, 0, width, 0, 0, width, height)
                val n = l.indices.count { l[it] != r[it] }
                if (n > 0) gaps[key] = maxOf(gaps[key] ?: 0, n)
                if (stage == "move" && frame in samples) {
                    val y = samples.indexOf(frame) * 54f + (54 - height) / 2
                    summary.drawBitmap(before, kind * 160f + 6, y, null)
                    summary.drawBitmap(actual, kind * 160f + 80, y, null)
                }
                before.eraseColor(0)
                actual.eraseColor(0)
            }
            if (kind == 0) {
                for (i in 0..540) {
                    val ms = (i * 1000f / 120).roundToInt()
                    reference.drawClock(left, ms)
                    render.draw(density, LayoutDirection.Ltr, right, side) {
                        pendingClock(Offset((width / 2).toFloat(), (height / 2).toFloat()), ms.toFloat(), Color(tone))
                    }
                    compare(i, "move")
                }
            } else {
                val stages = if (bubble) listOf("fade", "move", "read") else listOf("fade", "move", "read", "repeat")
                for (stage in stages) {
                    val two = stage == "read" || stage == "move"
                    val moving = stage == "move"
                    val duration = if (bubble && !moving) 150 else 220
                    assertEquals(duration, deliveryDuration(bubble, moving))
                    for (i in 0..ceil(duration * .12).toInt()) {
                        val raw = (i * 1000f / (120f * duration)).coerceAtMost(1f)
                        val original = CubicBezierInterpolator.DEFAULT.getInterpolation(raw)
                        if (bubble) reference.drawBubble(left, two, moving, original)
                        else reference.drawList(left, two, moving, original)
                        render.draw(density, LayoutDirection.Ltr, right, side) {
                            drawChecks(check, half, positions, tint, two, moving, DefaultEase.transform(raw), bubble)
                        }
                        compare(i, stage)
                    }
                }
            }
            before.recycle()
            actual.recycle()
        }
        java.io.File(ctx.cacheDir, "reference-status.png").outputStream().use {
            check(proof.compress(Bitmap.CompressFormat.PNG, 100, it))
        }
        proof.recycle()
        assertTrue("Differing pixels per frame $gaps, frame counts $frames", gaps.isEmpty())
    }

    @Test fun reactionAvatarsCountsLineWrappingAndInterruptedMovementFollowTheNativeRows() {
        for (density in listOf(1f, 1.5f, 2f, 2.625f, 3f, 3.5f, 4f)) {
            val metrics = ReactionLayout(density)
            for (space in listOf(98, 134, 173, 246, 309, 354, 427)) {
                val limit = ceil(space * density).toInt()
                val a = intArrayOf(1, 3, 0, 0, 2, 0, 1)
                val b = intArrayOf(0, 0, 2, 0, 3, 0, 1)
                val ca = intArrayOf(0, 0, 12, 21, 0, 15, 0)
                val cb = intArrayOf(19, 21, 0, 25, 0, 12, 0)
                val original = ReferenceChips(density, limit, a, ca)
                val updated = ReferenceChips(density, limit, b, cb)
                fun frame(faces: IntArray, count: IntArray, keys: String, reference: ReferenceChips): ReactionFrame {
                    val widths = keys.indices.associate { keys[it].toString() to metrics.width(faces[it], count[it]) }
                    val result = metrics.arrange(limit, widths)
                    assertEquals(reference.height, result.height)
                    for ((i, button) in reference.reactionButtons.withIndex()) {
                        val item = result.positions.getValue(keys[i].toString())
                        assertEquals(button.x.toFloat(), item.x, 0f)
                        assertEquals(button.y.toFloat(), item.y, 0f)
                        assertEquals(button.width, item.width)
                        assertEquals(button.height, metrics.height)
                    }
                    return result
                }
                val beforeKeys = "ABCDEFG"
                val afterKeys = "CDFHGEA"
                val before = frame(a, ca, beforeKeys, original)
                val after = frame(b, cb, afterKeys, updated)
                for (rate in listOf(60, 120)) for (i in 0..rate / 4) {
                    val t = MessageEase.transform(i * 4f / rate)
                    val result = before.towards(after, t)
                    val expected = ReferenceChips.scales(t)
                    val arriving = result.positions.getValue("H")
                    assertEquals(expected[0], arriving.scale, .000001f)
                    assertEquals(expected[1], arriving.alpha, .000001f)
                    if (t < 1f) {
                        val removed = result.positions.getValue("B")
                        assertEquals(expected[2], removed.scale, .000001f)
                        assertEquals(before.positions.getValue("B").x, removed.x, 0f)
                        assertEquals(before.positions.getValue("B").y, removed.y, 0f)
                    }
                    for (emoji in "ACDEFG") {
                        val expectedPosition = ReferenceChips.move(original.reactionButtons[beforeKeys.indexOf(emoji)],
                            updated.reactionButtons[afterKeys.indexOf(emoji)], t)
                        val actual = result.positions.getValue(emoji.toString())
                        assertArrayEquals(expectedPosition, floatArrayOf(actual.x, actual.y, actual.width.toFloat()), .001f)
                    }
                }
            }
        }
    }

    @Test fun reactionFacesMoveBetweenEveryPairOfVisibleSlotsWithoutJumping() {
        for (density in listOf(1f, 1.5f, 2f, 2.625f, 3f, 3.5f, 4f)) {
            val reference = ReferenceChips(density, 800, intArrayOf(3), intArrayOf(0))
            val step = (ReactionLayout(density).icon * .8f).toInt()
            for (from in 0..2) for (to in 0..2) {
                val face = ReactionFace(from * step)
                for (rate in listOf(60, 120)) for (i in 0..rate / 4) {
                    val t = MessageEase.transform(i * 4f / rate)
                    val expected = reference.face(from, to, t)
                    val moved = face.towards(to * step, t)
                    val added = face.copy(scale = 0f).towards(to * step, t)
                    val removed = face.towards(null, t)
                    assertArrayEquals(expected, floatArrayOf(moved.x.toFloat(), added.scale, added.scale,
                        removed.scale, removed.scale), 0f)
                }
            }
        }
    }

    @Test fun sendAndRecordGlyphsFollowBothDirectionsOfTheNativeAnimator() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.runOnMainSync {
            val mic = View(instrumentation.targetContext)
            for (record in listOf(false, true)) for (hz in listOf(60, 120)) {
                val spec = composerButtonTween(record)
                val from = if (record) 0f else 1f
                val to = 1f - from
                mic.alpha = from
                mic.scaleX = .1f + .9f * from
                mic.scaleY = mic.scaleX
                val native = dev.ondori.digues.reference.ReferenceComposer.swap(mic, record)
                assertEquals(native.totalDuration, spec.durationMillis.toLong())
                for (n in 0..kotlin.math.ceil(native.totalDuration * hz / 1000.0).toInt()) {
                    val ms = (n * 1000f / hz).roundToInt().toLong().coerceAtMost(native.totalDuration)
                    native.currentPlayTime = ms
                    val p = spec.easing.transform(ms.toFloat() / spec.durationMillis)
                    val progress = from + (to - from) * p
                    val frame = "record=$record hz=$hz ms=$ms"
                    assertEquals(frame, mic.alpha, progress, .000001f)
                    assertEquals(frame, mic.scaleX, .1f + .9f * progress, .000001f)
                    assertEquals(frame, mic.scaleY, .1f + .9f * progress, .000001f)
                }
            }
        }
    }

    @Test fun reactionStripMatchesTheStaggeredEmojiAndPointerAtEveryRefresh() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            val reveal = android.view.animation.OvershootInterpolator(.5f)
            for (count in 2..8) for (index in 0 until count) {
                val native = dev.ondori.digues.reference.ReferenceReactions.item(index, count)
                assertTrue(native.totalDuration <= PopupMotion.duration)
                for (hz in listOf(60, 120)) for (i in 0..kotlin.math.ceil(.33 * hz).toInt()) {
                    val ms = i * 1000f / hz
                    val p = reveal.getInterpolation((ms / 250f).coerceAtMost(1f))
                    val raw = dev.ondori.digues.reference.ReferenceReactions.pointer(p)
                    assertEquals(raw, PopupMotion.pointer(PopupMotion.reactions(ms)), .000001f)
                    native.setCurrentFraction(((ms - native.startDelay) / native.duration).coerceIn(0f, 1f))
                    val tag = "count=$count item=$index hz=$hz i=$i"
                    assertEquals(tag, native.animatedValue as Float, PopupMotion.reactionScale(ms, index, count), .000001f)
                }
            }
        }
    }

    @Test fun compareCropHandlesAndGridOnEveryFrameOfTheFade() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val fixture = instrumentation.context.resources.openRawResource(dev.ondori.digues.test.R.raw.reference_photo)
            .use(android.graphics.BitmapFactory::decodeStream)
        val width = 768
        val height = 576
        val proof = Bitmap.createBitmap(width * 2, height * 3, Bitmap.Config.ARGB_8888)
        val combined = Canvas(proof)
        val expected = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val frame = android.graphics.Rect(0, 0, width, height)
        val left = Canvas(expected)
        val right = Canvas(actual)
        val brush = Paint(Paint.FILTER_BITMAP_FLAG)
        val ease = AccelerateDecelerateInterpolator()
        val bounds = listOf(RectF(177.75f, 80.125f, 590.25f, 492.625f), RectF(73.5f, 145.75f, 624.0f, 455.41f),
            RectF(248.1f, 43.1f, 540.5f, 518.25f))
        var count = 0
        try {
            for (scale in listOf(1f, 2.625f, 3f)) {
                val reference = dev.ondori.digues.reference.ReferenceCrop(width, height, scale)
                val renderer = PhotoCropFrame(scale)
                for ((i, rect) in bounds.withIndex()) for (step in 0..24) {
                    val time = step / 24f
                    left.drawBitmap(fixture, null, frame, brush)
                    right.drawBitmap(fixture, null, frame, brush)
                    reference.draw(left, rect, ease.getInterpolation(time))
                    renderer.draw(right, rect, width, height, ViewerEase.transform(time), true)
                    assertTrue("scale=$scale bounds=$rect step=$step", expected.sameAs(actual))
                    if (scale == 2.625f && step == i * 12) {
                        combined.drawBitmap(expected, 0f, (height * i).toFloat(), null)
                        combined.drawBitmap(actual, width.toFloat(), (height * i).toFloat(), null)
                    }
                    count++
                }
            }
            java.io.File(instrumentation.targetContext.cacheDir, "reference-crop.png").outputStream().use {
                check(proof.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
        } finally {
            fixture.recycle()
            expected.recycle()
            actual.recycle()
            proof.recycle()
        }
        assertEquals(225, count)
    }

    @Test fun compareSolidAndBitmapFadesOverEveryChatEdge() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val fixture = instrumentation.context.resources.openRawResource(dev.ondori.digues.test.R.raw.reference_photo)
            .use(android.graphics.BitmapFactory::decodeStream)
        val thumb = Bitmap.createScaledBitmap(fixture, 90, 60, true)
        val samples = listOf(WallpaperSample(0xff181117.toInt()), WallpaperSample(0xffb5c991.toInt()),
            WallpaperSample(thumb, IntArray(thumb.width * thumb.height).apply {
                thumb.getPixels(this, 0, thumb.width, 0, 0, thumb.width, thumb.height)
            }))
        val width = 480
        val height = 932
        val expected = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val frame = android.graphics.Rect(0, 0, width, height)
        val left = Canvas(expected)
        val right = Canvas(actual)
        val brush = Paint(Paint.FILTER_BITMAP_FLAG)
        var count = 0
        try {
            for (scale in listOf(1f, 2.625f, 3f)) {
                val span = ceil(48 * scale).toInt()
                val a = dev.ondori.digues.reference.ReferenceFade()
                val b = dev.ondori.digues.reference.ReferenceFade()
                for (offset in listOf(0, 1, 21, 107)) {
                    val top = ceil(82 * scale).toInt() + offset
                    val bottom = ceil(88 * scale).toInt() + offset
                    val renderer = WallpaperFade(width, height, top, bottom, span)
                    for (sample in samples) {
                        left.drawBitmap(fixture, null, frame, brush)
                        right.drawBitmap(fixture, null, frame, brush)
                        a.draw(left, android.graphics.Rect(0, 0, width, top), sample.color, sample.bitmap, -span)
                        b.draw(left, android.graphics.Rect(0, height - bottom, width, height), sample.color, sample.bitmap, span)
                        renderer.draw(right, sample)
                        assertTrue("sample=${sample.color}, offset=$offset, scale=$scale", expected.sameAs(actual))
                        count++
                    }
                }
            }
        } finally {
            fixture.recycle()
            thumb.recycle()
            expected.recycle()
            actual.recycle()
        }
        assertEquals(36, count)
    }

    @Test fun recordedWaveHandlesAndParticlesOverBothTrimDirections() {
        val audio = ByteArray(150) { index -> ((index * index * 23 + index * 11 + 42) % 31).toByte() }
        val samples = listOf(0, 9, 15, 23, 38, 48, 62, 77)
        val proof = Bitmap.createBitmap(1324, 126 * samples.size * 2, Bitmap.Config.ARGB_8888)
        val summary = Canvas(proof)
        var frames = 0
        var mismatch = 0
        val failures = mutableListOf<String>()
        for (hz in listOf(60, 120)) for (density in listOf(1f, 2.625f, 3f)) for (night in listOf(false, true)) {
            val width = (252 * density).roundToInt()
            val height = (48 * density).roundToInt()
            val tint = if (night) 0xffd860c4.toInt() else 0xffa9309a.toInt()
            val background = if (night) 0xff211820.toInt() else android.graphics.Color.WHITE
            val reference = ReferenceVoice.make(density, tint, night, audio)
            val bounds = RectF(0f, 0f, width.toFloat(), height.toFloat())
            val initial = VoiceWindow(VoiceTrim(8000), width, density)
            val track = VoiceTrack(initial, tint, night, true)
            val levels = initial.levels(audio.map { it.toFloat() })
            val actual = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val expected = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            var last = -16
            var first = -1
            for (i in 0 until hz * 13 / 10) {
                val millis = (1000f * i / hz).roundToInt()
                val a = ((millis - 90) / 210f).coerceIn(0f, 1f)
                val b = ((millis - 300) / 210f).coerceIn(0f, 1f)
                val restore = 1f - ((millis - 780) / 170f).coerceIn(0f, 1f)
                val clip = VoiceTrim(8000, (a * 2180f * restore).roundToInt().toLong(),
                    8000 - (b * 1740f * restore).roundToInt().toLong())
                val window = VoiceWindow(clip, width, density)
                val delta = (millis - last).toFloat()
                last = millis
                val elapsed = (millis / 1200f).coerceAtMost(1f)
                val target = when (millis) {
                    in 80 until 300 -> VoiceTarget.Start
                    in 300 until 510 -> VoiceTarget.End
                    else -> null
                }
                val press = (millis / 260f).coerceAtMost(1f)
                expected.eraseColor(background)
                actual.eraseColor(background)
                reference.draw(Canvas(expected), bounds, window.start, window.end,
                    window.start + elapsed * (window.end - window.start), 1f, target?.ordinal ?: -1, press, delta)
                track.draw(Canvas(actual), window, height.toFloat(), levels, elapsed, 1f, target, press, delta)
                if (density == 2.625f && hz == 60 && i in samples) {
                    val y = (samples.indexOf(i) + if (night) samples.size else 0) * height.toFloat()
                    summary.drawBitmap(expected, 0f, y, null)
                    summary.drawBitmap(actual, width.toFloat(), y, null)
                }
                frames++
                if (!expected.sameAs(actual)) {
                    mismatch++
                    if (first < 0) first = i
                }
            }
            if (first >= 0) failures.add("$hz Hz $density dark=$night first=$first")
            expected.recycle()
            actual.recycle()
        }
        java.io.File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "reference-trim.png")
            .outputStream().use { check(proof.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        proof.recycle()
        assertEquals("$mismatch / $frames differing frames. $failures", 0, mismatch)
    }

    @Test fun recordedPlayPauseContoursAndRotationWhileChangingDirection() {
        val expected = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        val actual = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        val a = Canvas(expected).apply { translate(18f, 48f) }
        val b = Canvas(actual).apply { translate(18f, 48f) }
        for (density in listOf(1f, 1.5f, 2f, 2.625f, 3f, 4f)) {
            val icon = RecordedPlayIcon(density)
            val reference = ReferencePlay(density)
            for (ms in (1..260) + (259 downTo 1)) {
                val progress = ms / 260f
                actual.eraseColor(0xff982688.toInt())
                expected.eraseColor(0xff982688.toInt())
                reference.draw(a, progress)
                icon.draw(b, progress, 255)
                assertTrue("recording button at $ms ms, density=$density", expected.sameAs(actual))
            }
        }
        actual.recycle()
        expected.recycle()
    }
}
