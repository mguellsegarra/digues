package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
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
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import dev.ondori.digues.media.avatarFile
import dev.ondori.digues.media.discardAttachment
import java.io.File

internal class AvatarDraft(private val store: AppStore, private val account: Long) {
    var file by mutableStateOf<File?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    private var disposed = false
    private var inUse = false

    fun replace(value: File?) {
        check(!inUse)
        val old = file
        file = value
        if (old != null && old != value) store.scope.launch { store.app.discardAttachment(account, old.path) }
    }

    fun pick(uri: Uri?) {
        if (uri == null || loading || inUse || disposed) return
        loading = true
        store.action(R.string.d_couldn_t_read_that_image) {
            try {
                val picked = store.app.avatarFile(account, uri)
                if (disposed) store.app.discardAttachment(account, picked.path) else replace(picked)
            } finally { loading = false }
        }
    }

    suspend fun <T> usePhoto(block: suspend (File?) -> T): T {
        check(!loading && !inUse && !disposed)
        inUse = true
        return try { block(file) } finally {
            inUse = false
            if (disposed) replace(null)
        }
    }

    fun close() {
        disposed = true
        if (!inUse) replace(null)
    }
}

@Composable
internal fun rememberAvatarDraft(account: Long): AvatarDraft {
    val store = LocalStore.current
    val draft = remember(account) { AvatarDraft(store, account) }
    DisposableEffect(draft) { onDispose(draft::close) }
    return draft
}

@Composable
internal fun PhotoChooser(draft: AvatarDraft, name: String, size: androidx.compose.ui.unit.Dp, enabled: Boolean, color: String? = null) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent(), draft::pick)
    val choose = s(if (draft.file == null) R.string.d_set_photo else R.string.d_change_photo)
    Box(contentAlignment = Alignment.Center) {
        Avatar(name, color, draft.file?.path, size, icon = if (draft.file == null) Icons.Outlined.AddAPhoto else null,
            modifier = Modifier.clip(CircleShape).clickable(enabled && !draft.loading, onClickLabel = choose) { picker.launch("image/*") })
        if (draft.loading) CircularProgressIndicator(Modifier.size(28.dp), color = Color.White, strokeWidth = 2.dp)
        if (draft.file != null && enabled && !draft.loading) {
            IconButton(onClick = { draft.replace(null) }, modifier = Modifier.align(Alignment.TopEnd).size(28.dp)) {
                Icon(Icons.Outlined.Close, s(R.string.d_remove_photo), Modifier.size(22.dp)
                    .background(Color.Black.copy(.65f), CircleShape).padding(3.dp), Color.White)
            }
        }
    }
}
