package dev.aarso.mail.app.widget

import android.app.PendingIntent
import android.content.Context
import android.text.format.DateFormat
import com.asystemofcells.widgetkit.Face
import com.asystemofcells.widgetkit.WidgetKit
import dev.aarso.mail.app.MainActivity
import dev.aarso.mail.app.R
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.MessageHeader
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Date
import java.util.Locale

/** What each widget says about its facts. Every word comes from `res/values/widgets.xml`. */
class Faces(private val c: Context, private val now: Long = System.currentTimeMillis(), private val zone: ZoneId = ZoneId.systemDefault()) {

    private fun s(id: Int, vararg args: Any) = c.getString(id, *args)
    private fun many(id: Int, n: Int) = c.resources.getQuantityString(id, n, n)
    private fun open(what: String): PendingIntent = WidgetKit.open(c, MainActivity::class.java, what)
    private val locale: Locale get() = c.resources.configuration.locales[0]

    /** Always with its day, because a widget may be read long after it was drawn: "Wed 14:05", or "3 Nov" beyond a week. */
    fun time(at: Long): String {
        if (at <= 0) return ""
        val days = kotlin.math.abs(at - now) / 86_400_000L
        val pattern = if (days < 6) DateFormat.getBestDateTimePattern(locale, "EEE") else DateFormat.getBestDateTimePattern(locale, "dMMM")
        val day = DateFormat.format(pattern, Date(at)).toString()
        return if (days < 6) day + " " + DateFormat.getTimeFormat(c).format(Date(at)) else day
    }

    private fun face(label: String, glyph: Int, checkedAt: Long = 0): Face = Face().label(label).glyph(glyph).asOf(time(checkedAt))

    /** The time in the corner means "last checked"; a screen reader is told so. */
    private fun Face.spoken(checkedAt: Long): Face = says(
        listOf(label, title, body.replace("\n", ". "), if (checkedAt > 0) s(R.string.mw_checked, time(checkedAt)) else "").filter { it.isNotEmpty() }.joinToString(". "),
    )

    private fun noAccount(label: String, glyph: Int): Face =
        face(label, glyph).title(s(R.string.mw_no_account)).body(s(R.string.mw_no_account_body)).tap(open(WidgetOpen.SETUP))

    fun trouble(): Face = face(s(R.string.app_name), R.drawable.mw_mail).title(s(R.string.mw_trouble)).body(s(R.string.mw_trouble_body)).tap(open(WidgetOpen.HOME))

    // ---- You've got ----

    fun unread(f: UnreadFacts): Face {
        val label = s(R.string.mw_unread)
        if (f.inboxes.isEmpty()) return noAccount(label, R.drawable.mw_mail)
        val face = face(label, R.drawable.mw_mail, f.checkedAt).tap(open(WidgetOpen.UNREAD))
        when {
            f.unread > 0 -> face.title(many(R.plurals.mw_unread_mail, f.unread)).body(if (f.people > 0) many(R.plurals.mw_from_people, f.people) else s(R.string.mw_none_from_people))
            f.checkedAt == 0L -> face.title(s(R.string.mw_not_checked)).body(s(R.string.mw_not_checked_body)).tap(open(WidgetOpen.HOME))
            else -> face.title(s(R.string.mw_nothing_unread))
        }
        if (f.inboxes.size > 1 || f.inboxes.any { it.signIn }) {
            // An account that stopped working comes first: its count is the one that can't be trusted.
            for (i in f.inboxes.sortedBy { !it.signIn }) face.row(
                Face.Row(
                    i.name, if (i.signIn) s(R.string.mw_sign_in) else "", "%,d".format(locale, i.unread),
                    if (i.signIn) R.drawable.mw_alert else R.drawable.mw_inbox, open(if (i.signIn) WidgetOpen.signIn(i.accountId) else WidgetOpen.inbox(i.accountId)),
                ),
            )
            if (f.inboxes.size > 2) face.more(f.inboxes.size, s(R.string.mw_more))
        }
        return face.spoken(f.checkedAt)
    }

    // ---- People, Starred: names only after Show ----

    fun people(f: ListFacts, shown: Boolean, press: PendingIntent?): Face = list(
        f, shown, press, s(R.string.mw_people), R.drawable.mw_person, WidgetOpen.PEOPLE,
        many(R.plurals.mw_unread_mail, f.total), if (f.part > 0) many(R.plurals.mw_replies, f.part) else "", s(R.string.mw_no_people), s(R.string.mw_no_people_body),
    )

    fun starred(f: ListFacts, shown: Boolean, press: PendingIntent?): Face = list(
        f, shown, press, s(R.string.mw_starred), R.drawable.mw_star, WidgetOpen.STARRED,
        many(R.plurals.mw_messages, f.total), if (f.part > 0) many(R.plurals.mw_unread_mail, f.part) else "", s(R.string.mw_no_starred), s(R.string.mw_no_starred_body),
    )

    private fun list(
        f: ListFacts, shown: Boolean, press: PendingIntent?, label: String, glyph: Int, place: String, title: String, part: String, none: String, noneBody: String,
    ): Face {
        if (!f.hasAccount) return noAccount(label, glyph)
        val face = face(label, glyph, f.checkedAt).tap(open(place))
        if (f.total == 0) return face.title(none).body(noneBody).spoken(f.checkedAt)
        face.title(title)
        if (shown) for (h in f.newest) face.row(Face.Row(h.from?.displayName() ?: s(R.string.mw_no_sender), subject(h), "", 0, open(WidgetOpen.message(h.id))))
        else face.body(part)
        face.pad(Face.Pad(if (shown) R.drawable.mw_hide else R.drawable.mw_show, s(if (shown) R.string.mw_hide else R.string.mw_show), press))
        return face.spoken(f.checkedAt)
    }

    /** A subject often holds the code itself, so a message with one is named for what it is. */
    private fun subject(h: MessageHeader): String = when {
        h.category == Category.OTP || h.otpCode != null -> s(R.string.mw_code)
        h.subject.isBlank() -> s(R.string.mw_no_subject)
        else -> h.subject
    }

    // ---- The day ----

    fun day(f: DayFacts): Face {
        val label = f.day.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "EEEdMMM"), locale))
        if (!f.hasAccount) return noAccount(label, R.drawable.mw_week)
        val face = face(label, R.drawable.mw_week).tap(open(WidgetOpen.day(f.day)))
        if (!f.checkedToday) {
            face.title(s(R.string.mw_day_not_checked)).tap(open(WidgetOpen.HOME))
            if (f.checkedAt > 0) face.body(s(R.string.mw_last_checked, time(f.checkedAt)))
            return face.spoken(0)
        }
        val today = f.arrived.last()
        face.asOf(DateFormat.getTimeFormat(c).format(Date(f.checkedAt)))
        face.title(if (today == 0) s(R.string.mw_day_none) else many(R.plurals.mw_arrived, today))
        if (today > 0) face.body(if (f.unread > 0) many(R.plurals.mw_still_unread, f.unread) else s(R.string.mw_all_read))
        if (f.arrived.size > 1) {
            val letters = f.arrived.indices.map { f.day.minusDays((f.arrived.lastIndex - it).toLong()).dayOfWeek.getDisplayName(TextStyle.NARROW, locale) }
            face.art(WeekArt(f.arrived, letters))
        }
        face.spoken(f.checkedAt)
        if (f.arrived.size > 1) face.says(face.says + ". " + s(R.string.mw_days_before, f.arrived.dropLast(1).joinToString(", ")))
        return face
    }

    // ---- Later ----

    fun later(f: LaterFacts): Face {
        val label = s(R.string.mw_later)
        if (!f.hasAccount) return noAccount(label, R.drawable.mw_clock)
        val face = face(label, R.drawable.mw_clock)
        val replies = if (f.reminders > 0) many(R.plurals.mw_reply_reminders, f.reminders) else ""
        when {
            f.snoozed > 0 -> face.title(many(R.plurals.mw_snoozed, f.snoozed))
                .body(listOf(s(R.string.mw_next_back, time(f.nextBack)), replies).filter { it.isNotEmpty() }.joinToString("\n")).tap(open(WidgetOpen.SNOOZED))
            f.reminders > 0 -> face.title(replies).body(s(R.string.mw_next, time(f.nextReminder))).tap(open(WidgetOpen.SENT))
            else -> face.title(s(R.string.mw_no_snoozed)).body(s(R.string.mw_no_snoozed_body)).tap(open(WidgetOpen.SNOOZED))
        }
        return face.spoken(0)
    }

    // ---- To send ----

    private class Line(val title: String, val about: String, val glyph: Int, val open: String)

    fun send(f: SendFacts): Face {
        val label = s(R.string.mw_send)
        if (!f.hasAccount) return noAccount(label, R.drawable.mw_outbox)
        // The most pressing first: it is the one line left at the smallest size.
        val lines = buildList {
            if (f.notSent > 0) add(Line(many(R.plurals.mw_not_sent, f.notSent), s(R.string.mw_not_sent_body), R.drawable.mw_alert, WidgetOpen.OUTBOX))
            if (f.unsure > 0) add(Line(many(R.plurals.mw_unsure, f.unsure), s(R.string.mw_unsure_body), R.drawable.mw_question, WidgetOpen.OUTBOX))
            if (f.waiting > 0) add(Line(many(R.plurals.mw_waiting, f.waiting), if (f.nextSend > 0) s(R.string.mw_next_send, time(f.nextSend)) else "", R.drawable.mw_outbox, WidgetOpen.OUTBOX))
            if (f.drafts > 0) add(Line(many(R.plurals.mw_drafts, f.drafts), s(R.string.mw_drafts_body), R.drawable.mw_draft, WidgetOpen.DRAFTS))
        }
        val first = lines.firstOrNull() ?: return face(label, R.drawable.mw_outbox).title(s(R.string.mw_nothing_to_send)).body(s(R.string.mw_nothing_to_send_body)).tap(open(WidgetOpen.DRAFTS)).spoken(0)
        val face = face(label, first.glyph).title(first.title).body(first.about).tap(open(first.open))
        for (l in lines.drop(1)) face.row(Face.Row(l.title, l.about, "", l.glyph, open(l.open)))
        return face.spoken(0)
    }

    // ---- Quick start ----

    fun quick(hasAccount: Boolean): Face {
        val label = s(R.string.app_name)
        if (!hasAccount) return noAccount(label, R.drawable.mw_pencil)
        return face(label, R.drawable.mw_pencil).title(s(R.string.mw_new_message)).tap(open(WidgetOpen.WRITE))
            .pad(Face.Pad(R.drawable.mw_pencil, s(R.string.mw_write), true, open(WidgetOpen.WRITE)))
            .pad(Face.Pad(R.drawable.mw_find, s(R.string.mw_find), open(WidgetOpen.FIND)))
            .pad(Face.Pad(R.drawable.mw_mail, s(R.string.mw_inbox), open(WidgetOpen.HOME)))
            .pad(Face.Pad(R.drawable.mw_draft, s(R.string.mw_drafts_pad), open(WidgetOpen.DRAFTS)))
    }
}
