package dev.aarso.mail.app.widget

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import com.asystemofcells.cellshell.RoomEdge
import dev.aarso.mail.app.ui.Screen
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.Draft
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.Flags
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.Mailbox
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.search.MailSearch
import dev.aarso.mail.store.MailStore
import dev.aarso.mail.store.OutboxState
import dev.aarso.mail.sync.Clock
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId

/** What the widgets read from a real store, and where their presses lead. */
class MailFactsTest {
    private val zone = ZoneId.of("Asia/Kolkata")
    private val now = at("2026-12-30T14:05")
    private val file = File.createTempFile("widgets", ".db").apply { delete() }
    private val store = MailStore(BundledSQLiteDriver(), file.path)
    private val search = MailSearch(store, zone, Clock { now })
    private var uid = 1L

    private fun at(local: String) = LocalDateTime.parse(local).atZone(zone).toInstant().toEpochMilli()
    private fun facts(checks: Checks = Checks()) = MailFacts(store, search, checks, now, zone)
    private val HOUR = 3_600_000L

    @After fun close() { store.close(); for (s in listOf("", "-wal", "-shm")) File(file.path + s).delete() }

    private suspend fun account(email: String, provider: String): Pair<Account, Map<MailboxRole, Mailbox>> {
        val a = store.saveAccount(Account(email = email, displayName = "Meera", providerId = provider, protocol = IncomingProtocol.IMAP, auth = AuthKind.APP_PASSWORD, secret = SecretRef("t")))
        val boxes = store.upsertMailboxes(a.id, listOf(MailboxRole.INBOX, MailboxRole.SENT, MailboxRole.ARCHIVE, MailboxRole.JUNK).map { Mailbox(accountId = a.id, remoteId = it.name, name = it.name, role = it) }, removeOthers = false)
        return a to boxes.associateBy { it.role }
    }

    private suspend fun mail(box: Mailbox, from: String, category: Category, ago: Long, flags: Int = 0): MessageHeader =
        store.insertMessages(listOf(MessageHeader(accountId = box.accountId, mailboxId = box.id, uid = uid, messageId = "<${uid++}@t>", threadKey = "t$uid", subject = "s", from = EmailAddress(from), receivedAt = now - ago, sentAt = now - ago, flags = flags, category = category))).first()

    @Test fun nothingYet() = runBlocking {
        assertFalse(facts().hasAccount())
        assertTrue(facts().unread().inboxes.isEmpty())
        assertFalse(facts().people().hasAccount)
        assertFalse(facts().day().hasAccount)
        assertEquals(SendFacts(false, 0, 0, 0, 0, 0), facts().send())
    }

    @Test fun countsWhatTheListsShow() = runBlocking {
        val (a, boxes) = account("meera@daryavadi.example", "custom")
        val (b, more) = account("meera@gmail.com", "gmail")
        val inbox = boxes.getValue(MailboxRole.INBOX)
        mail(inbox, "tomas@quill.example", Category.PEOPLE, HOUR)
        val newest = mail(inbox, "ishaan@rao.example", Category.REPLIES, HOUR / 2)
        mail(inbox, "news@pier.example", Category.NEWSLETTERS, 2 * HOUR)
        mail(inbox, "tomas@quill.example", Category.PEOPLE, 3 * HOUR, Flags.SEEN or Flags.FLAGGED)
        mail(more.getValue(MailboxRole.INBOX), "shop@net.example", Category.RECEIPTS, 26 * HOUR)
        mail(boxes.getValue(MailboxRole.JUNK), "x@spam.example", Category.OTHER, HOUR)
        mail(boxes.getValue(MailboxRole.SENT), "meera@daryavadi.example", Category.OTHER, HOUR)
        val snoozed = mail(inbox, "tomas@quill.example", Category.PEOPLE, 50 * HOUR)
        store.setSnooze(listOf(snoozed.id), now + 19 * HOUR)

        val u = facts(Checks(mapOf(a.id to now - 1000, b.id to now - 9000), setOf(b.id))).unread()
        assertEquals(4, u.unread)
        assertEquals(listOf(InboxFact(a.id, "daryavadi.example", 3, false), InboxFact(b.id, "Gmail", 1, true)), u.inboxes)
        assertEquals(2, u.people)
        assertEquals("the oldest check speaks for all", now - 9000, u.checkedAt)

        val p = facts().people()
        assertEquals(2, p.total); assertEquals(1, p.part); assertEquals(newest.id, p.newest.first().id)
        assertEquals(1, facts().starred().total)

        val d = facts(Checks(mapOf(a.id to now, b.id to now))).day()
        assertEquals(listOf(0, 0, 0, 0, 0, 1, 4), d.arrived)
        assertEquals(3, d.unread)
        assertTrue(d.checkedToday)
        assertFalse("one account has not been asked today", facts(Checks(mapOf(a.id to now, b.id to now - 15 * HOUR))).day().checkedToday)

        store.addReminder(newest.id, "followup", now + 40 * HOUR)
        assertEquals(LaterFacts(true, 1, now + 19 * HOUR, 1, now + 40 * HOUR), facts().later())
    }

    @Test fun onlyDaysThePhoneKeeps() = runBlocking {
        val (a, _) = account("meera@daryavadi.example", "custom")
        store.saveAccount(a.copy(sync = a.sync.copy(windowDays = 3)))
        assertEquals(3, facts().day().arrived.size)
    }

    @Test fun whatIsStillToGo() = runBlocking {
        val (a, _) = account("meera@daryavadi.example", "custom")
        val d = Draft(accountId = a.id, from = EmailAddress(a.email), subject = "s")
        store.saveDraft(d)
        val later = store.enqueueOutgoing(d, now + 4 * HOUR, now)
        assertEquals(SendFacts(true, 0, 0, 1, now + 4 * HOUR, 1), facts().send())
        store.enqueueOutgoing(d, now, now)
        assertEquals("one goes now, so no time is given", 0, facts().send().nextSend)
        store.setOutboxState(later, OutboxState.FAILED, "no")
        store.setOutboxState(store.enqueueOutgoing(d, now, now), OutboxState.UNSURE)
        store.setOutboxState(store.enqueueOutgoing(d, now, now), OutboxState.FILING)
        assertEquals("sent but not yet filed is sent", SendFacts(true, 1, 1, 1, 0, 1), facts().send())
    }

    @Test fun namesNeverHoldAnAddress() = runBlocking {
        val (a, _) = account("meera.sathe@gmail.com", "gmail")
        val (b, _) = account("boats@gmail.com", "gmail")
        val (c, _) = account("meera@daryavadi.example", "custom")
        assertEquals(mapOf(a.id to "Gmail 1", b.id to "Gmail 2", c.id to "daryavadi.example"), MailFacts.names(listOf(a, b, c)))
    }

    @Test fun pressesLeadOnlyToKnownPlaces() = runBlocking {
        val (a, _) = account("meera@daryavadi.example", "custom")
        val all = listOf(a)
        fun page(s: Screen) = WidgetOpen.To.Page(s)
        assertEquals(page(Screen.Mailbox("Unread", WidgetQueries.UNREAD)), WidgetOpen.read("unread", all, zone))
        assertEquals(page(Screen.Reader(12)), WidgetOpen.read(WidgetOpen.message(12), all, zone))
        assertEquals(page(Screen.Mailbox("daryavadi.example", "in:inbox", setOf(a.id))), WidgetOpen.read(WidgetOpen.inbox(a.id), all, zone))
        assertEquals(page(Screen.AccountSetup(a.id)), WidgetOpen.read(WidgetOpen.signIn(a.id), all, zone))
        assertEquals(WidgetOpen.To.Room(RoomEdge.RIGHT), WidgetOpen.read("find", all, zone))
        assertEquals(WidgetOpen.To.Write, WidgetOpen.read("write", all, zone))
        for (bad in listOf(null, "", "send", "delete:1", "message:0", "message:x", "inbox:99", "signin:99", "day:soon", "unread".repeat(20))) assertNull(bad, WidgetOpen.read(bad, all, zone))
        assertEquals("with no account every press leads to adding one", page(Screen.AccountSetup()), WidgetOpen.read("write", emptyList(), zone))
    }
}
