package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.gestures.*
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.*
import dev.ondori.digues.media.*
import kotlin.math.*

internal enum class EditMode { Crop, Tone, Paint }
internal val paintPalette = listOf(0xFFFF3B40, 0xFFFF9229, 0xFFFFD834, 0xFF3AD869, 0xFF30A5FF, 0xFFB660EB, 0xFFFFFFFF, 0xFF0A0B0B)
internal val paintColorLabels = listOf(R.string.d_red, R.string.d_orange, R.string.android_yellow, R.string.d_green,
    R.string.d_blue, R.string.d_purple, R.string.android_white, R.string.d_black)
internal class EditorState(
    val account: Long, private val assetBudget: Long = (Runtime.getRuntime().maxMemory() / 6).coerceAtMost(48L shl 20)
) {
    val captions = PhotoCaptions()
    var imageSize by mutableStateOf<MediaSize?>(null)
    fun fitted(mark: PhotoMark): PhotoMark {
        val image = imageSize ?: return mark
        return captions.fitted(mark, edit.crop, edit.aspect(image.width, image.height))
    }

    var edit by mutableStateOf(PhotoEdit())
    var mode by mutableStateOf(EditMode.Crop)
    var draggingCrop by mutableStateOf(false)
    var color by mutableIntStateOf(paintPalette.first().toInt())
    var tool by mutableStateOf(PaintTool.Pen)
    var weight by mutableFloatStateOf(1f)
    var live by mutableStateOf<PhotoMark?>(null)
    var selected by mutableIntStateOf(-1)
    val selection get() = edit.marks.getOrNull(selected)?.takeIf { it.movable }
    var hideHandles by mutableStateOf(false)
    var choosing by mutableStateOf(false)
    var writing by mutableStateOf<PhotoMark?>(null)
    var loading by mutableStateOf(false)
    private val settings = mutableMapOf<PaintTool, Pair<Int, Float>>()
    val assets = mutableStateMapOf<String, Bitmap>()
    val previous = mutableStateListOf<PhotoEdit>()
    val following = mutableStateListOf<PhotoEdit>()

    fun choose(brush: PaintTool) {
        settings[tool] = color to weight
        selected = -1
        tool = brush
        weight = settings[tool]?.second ?: 1f
        color = settings[tool]?.first ?: paintPalette.first().toInt()
    }

    private fun center() = ImagePoint((edit.crop.left + edit.crop.right) / 2f, (edit.crop.top + edit.crop.bottom) / 2f)

    fun caption(label: String = "") = PhotoMark(PaintTool.Text, Color.White.toArgb(), listOf(center()), label)
    fun insert(mark: PhotoMark) {
        commit(edit.copy(marks = edit.marks + mark))
        selected = edit.marks.lastIndex
    }

    fun addSticker(key: String, bitmap: Bitmap): Boolean {
        if (key !in assets) {
            val cost = bitmap.allocationByteCount.toLong()
            val active = edit.marks.mapNotNullTo(mutableSetOf()) { it.sticker }
            if (cost + active.sumOf { assets[it]?.allocationByteCount?.toLong() ?: 0L } > assetBudget) return false
            if (cost + assets.values.sumOf { it.allocationByteCount.toLong() } > assetBudget) {
                val keep = active.toMutableSet()
                var available = assetBudget - cost - keep.sumOf { assets.getValue(it).allocationByteCount.toLong() }
                for (i in previous.indices.reversed()) {
                    for (mark in previous[i].marks) {
                        val id = mark.sticker ?: continue
                        if (keep.add(id)) available -= assets.getValue(id).allocationByteCount
                    }
                    if (available < 0L) {
                        previous.removeRange(0, i + 1)
                        break
                    }
                }
            }
            assets[key] = bitmap
        }
        val scale = minOf(edit.crop.width, edit.crop.height)
        insert(PhotoMark(PaintTool.Sticker, Color.White.toArgb(), listOf(center()), sticker = key, weight = scale))
        return true
    }

    fun commit(value: PhotoEdit, before: PhotoEdit = edit) {
        if (value == before) return
        previous.add(before)
        if (previous.size > 80) previous.removeAt(0)
        following.clear()
        edit = value
        if (assets.isNotEmpty()) {
            val current = (previous.asSequence() + value).flatMap { it.marks.asSequence() }
                .mapNotNull { it.sticker }.toSet()
            assets.keys.toList().forEach { if (it !in current) assets.remove(it) }
        }
    }

    fun undo() {
        if (previous.isEmpty()) return
        selected = -1
        following.add(edit)
        edit = previous.removeAt(previous.lastIndex)
    }

    fun redo() {
        if (following.isEmpty()) return
        selected = -1
        previous.add(edit)
        edit = following.removeAt(following.lastIndex)
    }
}

@Composable
internal fun PhotoEditor(file: MediaFile, close: () -> Unit, done: (LibraryItem) -> Unit) {
    val context = LocalContext.current
    val store = LocalStore.current
    val state = remember(file) { EditorState(file.account) }
    val scope = rememberCoroutineScope()
    var saving by remember(file) { mutableStateOf(false) }
    var bitmap by remember(file) { mutableStateOf(MediaCache.preview(file, 1440)) }
    var blurred by remember(file) { mutableStateOf<Bitmap?>(null) }
    var confirming by remember(file) { mutableStateOf(false) }
    val finish = {
        if (!saving) {
            if (state.edit.changed) confirming = true else close()
        }
    }
    BackHandler(onBack = finish)
    if (confirming) Confirm(s(R.string.d_discard_all_changes), s(R.string.d_discard),
        { confirming = false }, danger = true, confirm = close)
    LaunchedEffect(file) {
        val preview = optional { MediaCache.thumbnail(file, 1440) }
        if (preview == null) {
            store.error = R.string.d_couldn_t_open_photo
            close()
            return@LaunchedEffect
        }
        state.imageSize = MediaSize(preview.width, preview.height)
        bitmap = preview
        blurred = withContext(Dispatchers.Default) { PhotoRenderer.blurred(preview) }
    }
    val guard = if (!saving) Modifier else Modifier.clearAndSetSemantics {
        progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
    }.pointerInput(Unit) {
        awaitPointerEventScope {
            while (true) awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial).changes.forEach { it.consume() }
        }
    }
    Column(Modifier.fillMaxSize().background(Color.Black).systemBarsPadding().then(guard)) {
        Row(Modifier.fillMaxWidth().padding(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.Outlined.Close, R.string.d_cancel, tint = Color.White, onClick = finish)
            Spacer(Modifier.weight(1f))
            Tool(Icons.AutoMirrored.Outlined.Undo, R.string.d_undo, tint = Color.White, enabled = state.previous.isNotEmpty(),
                onClick = state::undo)
            Tool(Icons.AutoMirrored.Outlined.Redo, R.string.d_redo, tint = Color.White, enabled = state.following.isNotEmpty(),
                onClick = state::redo)
            if (state.selection != null && state.mode == EditMode.Paint)
                Tool(Icons.Outlined.DeleteOutline, R.string.d_delete, tint = Color.White) {
                    state.commit(state.edit.without(state.selected))
                    state.selected = -1
                }
            else if (state.mode == EditMode.Paint)
                Tool(Icons.Outlined.LayersClear, R.string.d_clear_all, tint = Color.White, enabled = state.edit.marks.isNotEmpty()) {
                    state.selected = -1
                    state.commit(state.edit.copy(marks = emptyList()))
                }
            else Tool(Icons.Outlined.RestartAlt, R.string.d_reset, tint = Color.White, enabled = state.edit != PhotoEdit()) {
                state.selected = -1
                state.commit(PhotoEdit())
            }
            Spacer(Modifier.weight(1f))
            if (saving || state.loading) Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(25.dp), strokeWidth = 2.dp)
            } else Tool(Icons.Outlined.Done, R.string.d_done, tint = accentOnBlack, enabled = bitmap != null && !state.draggingCrop) {
                val changes = state.edit
                if (!changes.changed) {
                    close()
                    return@Tool
                }
                val assets = state.assets.toMap()
                saving = true
                scope.launch {
                    try {
                        val item = PhotoRenderer.export(context, file.account, file.path, changes, assets)
                        if (store.accountId == file.account && state.edit == changes) done(item)
                        else context.discardAttachment(file.account, item.owned)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        store.error = R.string.d_couldn_t_save
                    } finally { saving = false }
                }
            }
        }
        Box(Modifier.fillMaxWidth().weight(1f).padding(16.dp), contentAlignment = Alignment.Center) {
            val image = bitmap
            if (image == null) Busy() else EditorCanvas(image, blurred, state)
        }
        Box(Modifier.fillMaxWidth().heightIn(max = 210.dp).verticalScroll(rememberScrollState()).padding(vertical = 6.dp)) {
            when (state.mode) {
                EditMode.Crop -> CropControls(state)
                EditMode.Tone -> ToneControls(state)
                EditMode.Paint -> PaintControls(state)
            }
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 5.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
            for (choice in EditMode.entries) {
                val (icon, label) = when (choice) {
                    EditMode.Crop -> Icons.Outlined.Crop to R.string.d_crop
                    EditMode.Tone -> Icons.Outlined.Tune to R.string.d_adjustments
                    EditMode.Paint -> Icons.Outlined.Brush to R.string.d_draw
                }
                val tint = if (state.mode == choice) accentOnBlack else Color.White
                Column(Modifier.weight(1f).selectable(state.mode == choice, role = Role.Tab) { state.selected = -1; state.mode = choice }.padding(5.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(icon, null, Modifier.size(24.dp), tint)
                    Text(s(label), Modifier.padding(top = 4.dp), fontSize = 13.sp, color = tint,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
private fun EditorCanvas(image: Bitmap, blur: Bitmap?, state: EditorState) {
    val aspect = state.edit.aspect(image.width, image.height)
    val knob = accentOnBlack
    val description = s(R.string.d_edit_photo)
    val scope = rememberCoroutineScope()
    val view = androidx.compose.ui.platform.LocalView.current
    val overlay = cropOverlay(state)
    Canvas(Modifier.aspectRatio(aspect)
        .semantics { contentDescription = description }.pointerInput(state.mode, state.tool, aspect) {
        awaitEachGesture {
            val down = awaitFirstDown()
            val original = state.edit
            val point = down.position
            val w = size.width.toFloat().coerceAtLeast(1f)
            val h = size.height.toFloat().coerceAtLeast(1f)
            fun normalized(p: Offset) = ImagePoint(p.x / w, p.y / h).clamped()
            down.consume()
            when (state.mode) {
                EditMode.Crop -> trackCrop(state, down)
                EditMode.Paint -> {
                    val hit = state.hitMark(point, w, h, density)
                    if (hit != null) {
                        transformMark(state, hit.first, hit.second, original, w, h, scope, view)
                        return@awaitEachGesture
                    }
                    val selected = state.selected >= 0
                    state.selected = -1
                    val tool = state.tool
                    var mark = PhotoMark(tool, state.color, listOf(normalized(point)), weight = state.weight)
                    state.live = mark
                    try {
                        val ended = drag(down.id) { event ->
                            event.consume()
                            val next = normalized(event.position)
                            val points = if (tool == PaintTool.Arrow) listOf(mark.points.first(), next) else mark.points + next
                            mark = mark.copy(points = points)
                            state.live = mark
                        }
                        if (ended && !(selected && mark.points.size == 1)) state.commit(original.copy(marks = original.marks + mark))
                    } finally {
                        state.live = null
                    }
                }
                EditMode.Tone -> Unit
            }
        }
    }) {
        val edit = state.edit
        clipRect {
            PhotoRenderer.draw(drawContext.canvas.nativeCanvas, image, size.width, size.height, edit, blur, state.assets, state.live, state.captions)
            if (state.mode == EditMode.Paint && !state.hideHandles) {
                state.selection?.let { drawPhotoHandles(it, knob, state.captions) }
            }
        }
        overlay()
    }
}

@Composable
private fun ToneControls(state: EditorState) {
    var beginning by remember { mutableStateOf<PhotoEdit?>(null) }
    val edit = state.edit
    Column(Modifier.padding(horizontal = 18.dp)) {
        for ((title, current, range) in listOf(Triple(R.string.d_brightness, edit.brightness, -.5f.. .5f),
            Triple(R.string.d_contrast, edit.contrast, 0f..2f), Triple(R.string.d_saturation, edit.saturation, 0f..2f))) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                val name = s(title)
                Text(name, Modifier.weight(.37f).padding(end = 8.dp), color = Color.White, fontSize = 14.sp, lineHeight = 17.sp)
                Box(Modifier.weight(.63f)) {
                    SliderTrack(name, current, range, 0, photo = true, centered = true, finish = {
                        beginning?.let { state.commit(state.edit, it) }
                        beginning = null
                    }) { value ->
                        if (beginning == null) beginning = state.edit
                        state.edit = when (title) {
                            R.string.d_brightness -> state.edit.copy(brightness = value)
                            R.string.d_contrast -> state.edit.copy(contrast = value)
                            else -> state.edit.copy(saturation = value)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PaintControls(state: EditorState) {
    val selection = state.selection
    var previous by remember { mutableStateOf<PhotoEdit?>(null) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 10.dp)) {
        PaintStrip(state)
        if (selection == null) {
            PaintColors(state.color) { state.color = it }
            SliderTrack(s(R.string.d_thickness), state.weight, .35f..2.6f, 0, photo = true) { state.weight = it }
        } else {
            Row(Modifier.fillMaxWidth().height(44.dp), horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically) {
                if (selection.tool == PaintTool.Text)
                    Tool(Icons.Outlined.Edit, R.string.d_edit, tint = Color.White) { state.writing = selection }
                Tool(Icons.AutoMirrored.Outlined.RotateRight, R.string.d_rotate, tint = Color.White) {
                    val mark = selection.copy(rotation = (selection.rotation + 90f) % 360f)
                    state.commit(state.edit.replacing(state.selected, mark))
                }
                Tool(Icons.Outlined.Flip, R.string.d_flip, tint = Color.White) {
                    state.commit(state.edit.replacing(state.selected, selection.copy(mirror = !selection.mirror)))
                }
                Tool(Icons.Outlined.Done, R.string.d_apply, tint = accentOnBlack) { state.selected = -1 }
            }
            SliderTrack(s(R.string.android_mark_size), selection.scale, selection.minimumScale..1.5f, 0, photo = true, finish = {
                previous?.let { state.commit(state.edit, it) }
                previous = null
            }) { size ->
                if (previous == null) previous = state.edit
                val mark = selection.copy(weight = size / selection.tool.thickness)
                state.edit = state.edit.replacing(state.selected, mark)
            }
        }
    }
    PhotoInserts(state)
}
