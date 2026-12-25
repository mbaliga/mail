package dev.aarso.mail.sync

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import dev.aarso.mail.intel.HeuristicAnalyzer
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import dev.aarso.mail.store.MailStore
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/** What is on the phone matches the period chosen for the account, whatever happened to the syncs before. */
class PeriodTest {

    private lateinit var dir: File
    private lateinit var store: MailStore
    private val server = FakeImapServer().apply { honoursSince = true }
    private val today = LocalDate.of(2026, 12, 1)
    private var now = today.atTime(12, 0).toInstant(ZoneOffset.UTC)
    private val secrets = object : SecretStore {
        override suspend fun get(ref: SecretRef) = "pw"
        override suspend fun put(ref: SecretRef, value: String) = Unit
        override suspend fun delete(ref: SecretRef) = Unit
    }
    private val tokens = object : TokenProvider { override suspend fun accessToken(account: Account, forceRefresh: Boolean) = "unused" }
    private val arrived = ArrayList<String>()

    @Before fun setUp() {
        dir = createTempDir("mailperiod")
        store = MailStore(BundledSQLiteDriver(), File(dir, "mail.db").absolutePath)
        runBlocking {
            store.saveAccount(Account(email = "me@example.org", displayName = "Me", providerId = "custom", protocol = IncomingProtocol.IMAP,
                incoming = ServerEndpoint("127.0.0.1", 1, Security.NONE, "me@example.org"), auth = AuthKind.PASSWORD, secret = SecretRef("acct")))
        }
    }

    @After fun tearDown() { store.close(); dir.deleteRecursively() }

    private fun mail(subject: String, daysAgo: Long, flags: Set<String> = emptySet()) {
        val d = today.minusDays(daysAgo)
        server.deliver("INBOX", """
            From: Ann <ann@example.net>
            To: me@example.org
            Subject: $subject
            Date: ${DateTimeFormatter.RFC_1123_DATE_TIME.format(d.atTime(10, 0).atOffset(ZoneOffset.UTC))}
            Message-ID: <${subject.replace(' ', '-')}@example.net>
            Content-Type: text/plain; charset=utf-8

            Hello.
        """, flags, date = DateTimeFormatter.ofPattern("dd-MMM-yyyy", Locale.ROOT).format(d))
    }

    /** One sync, as the app would run it, optionally with a different period or a connection that breaks. */
    private fun sync(days: Int? = null, dropAtFetch: Int = 0): Throwable? = runBlocking {
        server.dropAtFetch = dropAtFetch
        server.start().use { socket ->
            val a = store.accounts().single().let { it.copy(incoming = it.incoming!!.copy(port = socket.port), sync = if (days == null) it.sync else it.sync.copy(windowDays = days)) }
            store.saveAccount(a)
            val sync = MailSync(store, AccountConnector(secrets, tokens), HeuristicAnalyzer(), Clock { now.toEpochMilli() })
            sync.onNewMail = { _, fresh -> arrived += fresh.map { it.subject } }
            sync.sync(a).error
        }
    }

    private fun here(): Set<String> = runBlocking { store.queryHeaders("mb.role = 'INBOX'", emptyList(), limit = 1000) }.map { it.subject }.toSet()

    @Test fun `a first sync that was cut short is completed by the next`() {
        repeat(250) { mail("m$it", 60 - it / 5L) }
        assertNotNull(sync(dropAtFetch = 2))
        assertEquals("the newest hundred came before the connection broke", 100, here().size)
        assertNull(sync())
        assertEquals((0 until 250).map { "m$it" }.toSet(), here())
        assertEquals("filling in older mail is not news", emptyList<String>(), arrived)
    }

    @Test fun `new mail that was cut short is completed by the next sync`() {
        mail("old", 5)
        assertNull(sync())
        repeat(150) { mail("n$it", 0) }
        assertNotNull(sync(dropAtFetch = 2))
        assertNull(sync())
        assertEquals(151, here().size)
    }

    @Test fun `only what arrives after the first sync is new`() {
        mail("before", 3)
        assertNull(sync())
        assertEquals(emptyList<String>(), arrived)
        mail("after", 0)
        assertNull(sync())
        assertEquals(listOf("after"), arrived)
    }

    @Test fun `a longer period fetches the older mail, quietly`() {
        mail("last year", 300); mail("in summer", 120); mail("last month", 40); mail("yesterday", 1)
        assertNull(sync(days = 30))
        assertEquals(setOf("yesterday"), here())
        assertNull(sync(days = 90))
        assertEquals(setOf("yesterday", "last month"), here())
        assertNull(sync(days = 3650))
        assertEquals(setOf("yesterday", "last month", "in summer", "last year"), here())
        assertEquals(emptyList<String>(), arrived)
    }

    @Test fun `a shorter period lets the older mail go, and can be undone`() {
        mail("last month", 40); mail("starred", 40, setOf("\\Flagged")); mail("yesterday", 1)
        assertNull(sync(days = 90))
        assertEquals(3, here().size)
        assertNull(sync(days = 30))
        assertEquals(setOf("yesterday", "starred"), here())
        assertEquals("the server keeps all of it", 3, server.boxes.getValue("INBOX").messages.size)
        assertNull(sync(days = 90))
        assertEquals(setOf("yesterday", "starred", "last month"), here())
    }

    @Test fun `mail ages out as time passes`() {
        mail("then", 20); mail("now", 0)
        assertNull(sync(days = 30))
        assertEquals(setOf("then", "now"), here())
        now = Instant.ofEpochMilli(now.toEpochMilli() + 15 * MailSync.DAY)
        assertNull(sync())
        assertEquals(setOf("now"), here())
    }
}
