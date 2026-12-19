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
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import dev.ondori.digues.media.AttachmentDraft

@Composable
internal fun PollCreator(draft: AttachmentDraft) {
    val data = draft.poll
    val enabled = !draft.busy
    val keys = remember(draft) { mutableStateListOf<Int>().apply { addAll(data.options.indices) } }
    var next by remember { mutableIntStateOf(keys.size) }
    var focusing by remember { mutableStateOf<Int?>(null) }
    Column(Modifier.fillMaxSize().background(colors.background).verticalScroll(rememberScrollState())) {
        Section(s(R.string.d_question)) {
            PollField(data.question, R.string.d_ask_a_question, enabled, Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
                draft.poll = data.copy(question = it)
            }
        }
        Section(s(R.string.d_poll_options)) {
            for ((i, value) in data.options.withIndex()) key(keys[i]) {
                val focus = remember { FocusRequester() }
                LaunchedEffect(focusing) {
                    if (focusing == keys[i]) {
                        focus.requestFocus()
                        focusing = null
                    }
                }
                Row(Modifier.fillMaxWidth().padding(end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (data.quiz) Tool(if (i == data.correct) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                        R.string.d_mark_as_correct_answer, tint = if (i == data.correct) accent else secondary, enabled = enabled) {
                        draft.poll = data.copy(correct = i)
                    } else Spacer(Modifier.width(18.dp))
                    PollField(value, R.string.d_option, enabled, Modifier.weight(1f).focusRequester(focus)) { changed ->
                        draft.poll = draft.poll.copy(options = draft.poll.options.toMutableList().apply { set(i, changed) })
                    }
                    if (data.options.size > 2) Tool(Icons.Outlined.RemoveCircleOutline, R.string.d_remove_option, tint = secondary,
                        enabled = enabled) {
                        draft.poll = data.removed(i)
                        keys.removeAt(i)
                    }
                    if (i > 0) Tool(Icons.Outlined.KeyboardArrowUp, R.string.d_move_up, Modifier.size(40.dp), secondary, enabled) {
                        draft.poll = data.moved(i, i - 1)
                        keys.add(i - 1, keys.removeAt(i))
                    }
                }
                HorizontalDivider(Modifier.padding(start = 18.dp), color = colors.outlineVariant)
            }
            if (data.options.size < PollDraft.MAX) ActionRow(s(R.string.d_add_an_option), Icons.Outlined.AddCircleOutline) {
                if (enabled) {
                    focusing = next
                    keys.add(next++)
                    draft.poll = data.copy(options = data.options + "")
                }
            }
        }
        if (data.options.size < PollDraft.MAX) Hint(s(R.string.d_you_can_add_count_more_options, PollDraft.MAX - data.options.size))
        Section(s(R.string.d_settings)) {
            ToggleRow(s(R.string.d_anonymous_voting), data.anonymous) { if (enabled) draft.poll = data.copy(anonymous = it) }
            ToggleRow(s(R.string.d_multiple_answers), data.multiple) {
                if (enabled) draft.poll = data.copy(multiple = it, quiz = data.quiz && !it)
            }
            ToggleRow(s(R.string.d_quiz_mode), data.quiz) {
                if (enabled) draft.poll = data.copy(quiz = it, multiple = data.multiple && !it, correct = data.correct ?: 0)
            }
        }
        if (data.quiz) Section(s(R.string.d_explanation)) {
            PollField(data.explanation, R.string.d_explanation, enabled, Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
                draft.poll = data.copy(explanation = it)
            }
        }
        Spacer(Modifier.height(18.dp))
    }
}

@Composable
private fun PollField(text: String, hint: Int, enabled: Boolean, modifier: Modifier, change: (String) -> Unit) {
    BasicTextField(text, change, modifier.heightIn(min = 51.dp).padding(vertical = 13.dp), enabled = enabled,
        maxLines = 4, textStyle = TextStyle(color = ink, fontSize = 17.sp, lineHeight = 23.sp),
        cursorBrush = SolidColor(accent), decorationBox = { input ->
            Box(contentAlignment = Alignment.CenterStart) {
                if (text.isEmpty()) Text(s(hint), fontSize = 17.sp, color = secondary)
                input()
            }
        })
}
