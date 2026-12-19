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
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontFamily

@Composable
internal fun DeliveryLine.localized(): String {
    val locale = appLocale()
    val moment = time?.let { remember(it, locale) { ReceiptMoment.of(it, locale) } }
    return when (kind) {
        DeliveryKind.Sending -> s(R.string.d_sending)
        DeliveryKind.Failed -> s(R.string.d_not_sent_cd5f943d)
        DeliveryKind.Sent -> s(R.string.d_sent)
        DeliveryKind.Read -> when {
            count != null -> pluralStringResource(R.plurals.d_read_by_count, count, count)
            moment == null -> s(R.string.d_delivery_read)
            moment.today -> s(R.string.d_read_today_at_arg, moment.time)
            moment.yesterday -> s(R.string.d_read_yesterday_at_arg, moment.time)
            else -> s(R.string.d_read_arg_at_arg, moment.date, moment.time)
        }
        DeliveryKind.Received -> when {
            moment == null -> s(R.string.d_received)
            moment.today -> s(R.string.d_received_today_at_arg, moment.time)
            moment.yesterday -> s(R.string.d_received_yesterday_at_arg, moment.time)
            else -> s(R.string.d_received_arg_at_arg, moment.date, moment.time)
        }
    }
}

internal fun ChatController.resend(message: ChatMessage) {
    store.action(R.string.d_couldn_t_send) {
        val current = client.getMessage(message(message.id))
        check(current.id == message.id && current.chatId == chat && current.isOutgoing && current.state == 24)
        client.command("resend_messages", account, listOf(message.id))
        reload()
    }
}

@Composable
internal fun MessageInspection(c: ChatController, request: Inspection, close: () -> Unit) {
    val context = LocalContext.current
    val message = request.message
    val original = request.kind == InspectionKind.Original
    if (request.kind == InspectionKind.Report) {
        ReportMessage(message, close)
        return
    }
    var data by remember(c, request) { mutableStateOf<MessageDetails?>(null) }
    LaunchedEffect(c, request) {
        val value = optional {
            if (original) {
                val filters = c.store.filters
                val cleaned = !message.isOutgoing && !message.isInfo && c.store.options.cleanReceived
                withContext(Dispatchers.Default) {
                    MessageDetails.Original.parse(c.message(message.id), message.text, filters, cleaned)
                }
            } else c.client.messageReport(c.key, requireNotNull(c.info).chatType, message)
        }
        ensureActive()
        if (c.store.accountId != c.account || c.details != request) return@LaunchedEffect
        if (value == null) {
            close()
            c.store.error = R.string.d_something_went_wrong
        } else data = value
    }
    val model = data ?: return
    Sheet(close) {
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s(if (original) R.string.d_original_message else R.string.d_message_info), Modifier.weight(1f),
                fontSize = 19.sp, lineHeight = 24.sp, fontWeight = FontWeight.SemiBold)
            Tool(Icons.Outlined.ContentCopy, R.string.d_copy) {
                context.copyText(when (model) {
                    is MessageDetails.Report -> model.details
                    is MessageDetails.Original -> model.text
                })
            }
            Tool(Icons.Outlined.Close, R.string.d_close) { close() }
        }
        when (model) {
            is MessageDetails.Report -> MessageReport(model) {
                close()
                c.resend(model.message)
            }
            is MessageDetails.Original -> OriginalMessage(model)
        }
    }
}

@Composable
private fun OriginalMessage(model: MessageDetails.Original) {
    val store = LocalStore.current
    val activity = LocalActivity.current
    val tint = accent
    var invitation by remember { mutableStateOf<String?>(null) }
    fun open(url: String) {
        if (store.accountId != model.key.accountId) return
        if (DeepLink.parse(url) is DeepLink.Qr) invitation = url else openExternal(store, activity, url)
    }
    val annotated = remember(model, tint, activity, store) {
        buildAnnotatedString {
            append(model.text)
            for (range in model.removed) addStyle(SpanStyle(background = tint.copy(.18f)), range.first, range.last + 1)
            for (link in model.links) {
                addStyle(SpanStyle(color = tint), link.start, link.end)
                addLink(LinkAnnotation.Clickable(link.href, linkInteractionListener = { open(link.href) }), link.start, link.end)
            }
        }
    }
    Column(Modifier.heightIn(max = viewportSize().height * .72f).verticalScroll(rememberScrollState())) {
        SelectionContainer(Modifier.padding(14.dp).fillMaxWidth().heightIn(max = 320.dp)
            .background(colors.surfaceVariant.copy(.55f), RoundedCornerShape(20.dp))
            .verticalScroll(rememberScrollState()).padding(16.dp)) {
            Text(annotated, color = ink, fontSize = 16.sp, lineHeight = 22.sp)
        }
        if (model.removed.isNotEmpty()) Hint(s(R.string.d_highlighted_parts_were_removed_on_this_device))
        if (model.changed.isNotEmpty()) {
            var menu by remember { mutableStateOf(false) }
            Box {
                ActionRow(s(R.string.d_open), Icons.Outlined.OpenInBrowser) {
                    if (model.changed.size == 1) open(model.changed.first()) else menu = true
                }
                DropdownMenu(menu, { menu = false }) {
                    for (url in model.changed) DropdownMenuItem(text = {
                        Text(url, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }, onClick = { menu = false; open(url) })
                }
            }
        }
    }
    invitation?.let { JoinPrompt(it) { invitation = null } }
}

@Composable
private fun MessageReport(report: MessageDetails.Report, resend: () -> Unit) {
    val locale = appLocale()
    val message = report.message
    val readCount = report.readCount
    fun date(seconds: Long) = ReceiptMoment.detail(seconds, locale)
    LazyColumn(Modifier.heightIn(max = viewportSize().height * .72f)) {
        if (!message.isOutgoing || message.state >= 26) item { InfoLine(s(R.string.d_sent), date(message.timestamp)) }
        report.readAt?.let { item { InfoLine(s(R.string.d_delivery_read), date(it)) } }
        if (report.readers.isEmpty() && readCount != null) item { InfoLine(s(R.string.d_reads), "%,d".format(locale, readCount)) }
        if (!message.isOutgoing && message.receivedTimestamp > 0) item {
            InfoLine(s(R.string.d_received), date(message.receivedTimestamp))
        }
        report.disappearsAt?.let { item { InfoLine(s(R.string.d_disappears), date(it)) } }
        if (report.readers.isNotEmpty()) {
            item {
                SectionTitle(if (readCount == null) s(R.string.d_read_by)
                    else pluralStringResource(R.plurals.d_read_by_count, readCount, readCount))
            }
            items(report.readers, key = { it.person.id }) { row ->
                Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 7.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Avatar(row.person.displayName, row.person.color, row.person.profileImage, 36.dp)
                    Column {
                        Text(row.person.displayName, color = ink, fontSize = 16.sp, lineHeight = 21.sp)
                        Text(date(row.timestamp), color = secondary, fontSize = 13.sp, lineHeight = 18.sp)
                    }
                }
            }
        }
        if (message.isOutgoing && message.state == 24) item {
            SectionTitle(s(R.string.d_not_sent))
            report.failure?.takeIf { it.isNotBlank() }?.let { Hint(it) }
            ActionRow(s(R.string.d_resend), Icons.Outlined.Refresh, onClick = resend)
        }
        item { SectionTitle(s(R.string.d_technical_details)) }
        item {
            SelectionContainer(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp)) {
                Text(report.details, color = secondary, fontFamily = FontFamily.Monospace, fontSize = 13.sp,
                    lineHeight = 18.sp, letterSpacing = 0.sp)
            }
        }
    }
}

@Composable
private fun InfoLine(label: String, value: String) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 18.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, Modifier.weight(.42f), fontSize = 16.sp, lineHeight = 21.sp, color = ink)
        Text(value, Modifier.weight(.58f), fontSize = 14.sp, lineHeight = 19.sp, color = secondary,
            textAlign = androidx.compose.ui.text.style.TextAlign.End)
    }
}

private const val abuseAddress = "abuse@digues.me"

@Composable
private fun ReportMessage(message: ChatMessage, close: () -> Unit) {
    val activity = LocalActivity.current
    val context = LocalContext.current
    val subject = s(R.string.android_report_subject)
    val payload = s(R.string.android_report_sender) + ": " + message.sender.address + "\n" +
        s(R.string.android_report_type) + ": ${message.viewType} (#${message.id})\n\n" +
        message.reportExcerpt().ifEmpty { s(R.string.android_report_media) }
    var fallback by remember(message.id) { mutableStateOf(false) }
    LaunchedEffect(message.id, activity) {
        val url = Uri.parse("mailto:$abuseAddress?subject=${Uri.encode(subject)}&body=${Uri.encode(payload)}")
        fallback = activity == null || optional { activity.startActivity(Intent(Intent.ACTION_SENDTO, url)) } == null
        if (!fallback) close()
    }
    if (fallback) Confirm(s(R.string.d_report_message), s(R.string.d_copy_report), close,
        s(R.string.d_send_this_report_to_abuse_digues_me)) {
        context.copyText("$abuseAddress\n\n$payload")
        close()
    }
}
