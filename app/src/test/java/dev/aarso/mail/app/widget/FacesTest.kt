package dev.aarso.mail.app.widget

import android.app.Application
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import com.asystemofcells.widgetkit.Face
import com.asystemofcells.widgetkit.WidgetKit
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.MessageHeader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** What each widget says when it is empty, busy, hidden, shown, or out of date. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class FacesTest {
    private val c: Context = ApplicationProvider.getApplicationContext()
    private val zone = ZoneId.systemDefault()
    private val now = LocalDateTime.parse("2026-12-30T14:05").atZone(zone).toInstant().toEpochMilli()
    private val say = Faces(c, now, zone)
    private val press: PendingIntent = PendingIntent.getBroadcast(c, 1, Intent("x"), PendingIntent.FLAG_IMMUTABLE)
    private val DAY = 86_400_000L

    private fun Face.words() = (listOf(label, asOf, value, unit, title, body, foot, says) + rows.flatMap { listOf(it.title, it.sub, it.trail) } + pads.map { it.name }).joinToString("|")
    private fun opens(p: PendingIntent?) = shadowOf(p).savedIntent.getStringExtra(WidgetKit.EXTRA_OPEN)

    private val secret = MessageHeader(id = 7, accountId = 1, mailboxId = 1, subject = "Ferry times for Sunday", from = EmailAddress("meera@daryavadi.example", "Meera Sathe"), category = Category.PEOPLE)
    private val code = MessageHeader(id = 8, accountId = 1, mailboxId = 1, subject = "482913 is your code", from = EmailAddress("bank@pier.example", "Pier Bank"), otpCode = "482913")

    @Test fun withoutAnAccountEveryWidgetOffersToAddOne() {
        val none = ListFacts(false, 0, 0, emptyList(), 0)
        for (f in listOf(
            say.unread(UnreadFacts(emptyList(), 0, 0, 0)), say.people(none, false, press), say.starred(none, true, press),
            say.day(DayFacts(false, LocalDate.of(2026, 12, 30), listOf(0), 0, 0, false)), say.later(LaterFacts(false, 0, 0, 0, 0)), say.send(SendFacts(false, 0, 0, 0, 0, 0)), say.quick(false),
        )) {
            assertEquals("No account yet", f.title)
            assertEquals("setup", opens(f.tap))
            assertTrue(f.rows.isEmpty() && f.pads.isEmpty())
        }
    }

    @Test fun unread() {
        val gmail = InboxFact(1, "Gmail", 8, false)
        val f = say.unread(UnreadFacts(listOf(gmail, InboxFact(2, "Fastmail", 1204, false)), 1212, 1, now))
        assertEquals("1,212 unread", f.title)
        assertEquals("1 from a person", f.body)
        assertEquals(listOf("8", "1,204"), f.rows.map { it.trail })
        assertEquals("inbox:2", opens(f.rows[1].tap))
        assertTrue(f.asOf.startsWith("Wed "))
        assertTrue("one inbox needs no list of inboxes", say.unread(UnreadFacts(listOf(gmail), 8, 0, now)).rows.isEmpty())
        assertEquals("Nothing unread", say.unread(UnreadFacts(listOf(gmail.copy(unread = 0)), 0, 0, now)).title)
    }

    @Test fun unreadIsHonestAboutWhatItDoesNotKnow() {
        assertEquals("Not checked yet", say.unread(UnreadFacts(listOf(InboxFact(1, "Gmail", 0, false)), 0, 0, 0)).title)
        val f = say.unread(UnreadFacts(listOf(InboxFact(1, "Gmail", 3, false), InboxFact(2, "Fastmail", 1, true)), 4, 0, now - 9 * DAY))
        assertEquals("Fastmail", f.rows.first().title)
        assertEquals("Sign in again", f.rows.first().sub)
        assertEquals("signin:2", opens(f.rows.first().tap))
        assertEquals("an old check shows its date", "Dec 21", f.asOf)
    }

    @Test fun namesAndSubjectsWaitForShow() {
        for (list in listOf<(Boolean) -> Face>({ say.people(ListFacts(true, 3, 2, listOf(secret, code), now), it, press) }, { say.starred(ListFacts(true, 3, 2, listOf(secret, code), now), it, press) })) {
            val hidden = list(false)
            assertFalse(hidden.words(), hidden.words().contains("Meera") || hidden.words().contains("Ferry") || hidden.words().contains("daryavadi"))
            assertEquals(listOf("Show"), hidden.pads.map { it.name })
            val shown = list(true)
            assertEquals(listOf("Meera Sathe", "Pier Bank"), shown.rows.map { it.title })
            assertEquals("Ferry times for Sunday", shown.rows[0].sub)
            assertEquals("message:7", opens(shown.rows[0].tap))
            assertEquals(listOf("Hide"), shown.pads.map { it.name })
            assertFalse("a code never reaches the home screen", shown.words().contains("482913"))
            assertFalse("the screen reader's summary keeps names to the rows", shown.says.contains("Meera"))
        }
        val none = say.people(ListFacts(true, 0, 0, emptyList(), now), true, press)
        assertEquals("Nothing unread", none.title)
        assertTrue(none.pads.isEmpty())
    }

    @Test fun theDay() {
        val day = LocalDate.of(2026, 12, 30)
        val f = say.day(DayFacts(true, day, listOf(14, 9, 17, 12, 6, 3, 9), 4, now, true))
        assertEquals("9 arrived", f.title); assertEquals("4 still unread", f.body)
        assertTrue(f.label.contains("30"))
        assertEquals("day:2026-12-30", opens(f.tap))
        assertTrue(f.says.endsWith("The days before: 14, 9, 17, 12, 6, 3"))
        assertEquals("Nothing arrived", say.day(DayFacts(true, day, listOf(0, 0), 0, now, true)).title)
        val old = say.day(DayFacts(true, day, listOf(5, 0), 0, now - DAY, false))
        assertEquals("a day nobody checked is not a quiet day", "Not checked yet", old.title)
        assertTrue(old.body.startsWith("Last checked Tue"))
        assertTrue(old.art == null)
    }

    @Test fun later() {
        val f = say.later(LaterFacts(true, 3, now + DAY, 1, now + 2 * DAY))
        assertEquals("3 snoozed", f.title)
        assertTrue(f.body.startsWith("Next back Thu ") && f.body.endsWith("\n1 reply reminder"))
        assertEquals("2 reply reminders", say.later(LaterFacts(true, 0, 0, 2, now + DAY)).title)
        assertEquals("Nothing snoozed", say.later(LaterFacts(true, 0, 0, 0, 0)).title)
    }

    @Test fun whatDidNotGoComesFirst() {
        val f = say.send(SendFacts(true, 1, 1, 2, now + DAY, 3))
        assertEquals("1 not sent", f.title)
        assertEquals(listOf("1 may have gone", "2 waiting", "3 drafts"), f.rows.map { it.title })
        assertEquals("outbox", opens(f.tap)); assertEquals("drafts", opens(f.rows.last().tap))
        assertEquals("Nothing to send", say.send(SendFacts(true, 0, 0, 0, 0, 0)).title)
    }

    @Test fun quickStart() {
        val f = say.quick(true)
        assertEquals(listOf("write", "find", "home", "drafts"), f.pads.map { opens(it.tap) })
        assertEquals("write", opens(f.tap))
    }
}
