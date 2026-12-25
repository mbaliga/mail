package dev.aarso.mail.sync

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import dev.aarso.mail.ScriptedServer
import dev.aarso.mail.discovery.SendingFailedException
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.Mailbox
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import dev.aarso.mail.net.AuthenticationException
import dev.aarso.mail.store.MailStore
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** The two ends of an account's life: the check before it is saved, and what removing it leaves behind. */
class AccountLifecycleTest {

    private lateinit var dir: File
    private lateinit var store: MailStore
    private val secrets = object : SecretStore {
        val map = hashMapOf("s" to "right")
        override suspend fun get(ref: SecretRef) = map[ref.key]
        override suspend fun put(ref: SecretRef, value: String) { map[ref.key] = value }
        override suspend fun delete(ref: SecretRef) { map.remove(ref.key) }
    }
    private val tokens = object : TokenProvider { override suspend fun accessToken(account: Account, forceRefresh: Boolean) = "unused" }
    private val connector = AccountConnector(secrets, tokens)

    @Before fun open() { dir = Files.createTempDirectory("life").toFile(); store = MailStore(BundledSQLiteDriver(), File(dir, "m.db").absolutePath) }
    @After fun close() { store.close(); dir.deleteRecursively() }

    private fun account(email: String, imap: Int = 1, smtp: Int? = null) = Account(
        email = email, displayName = "Me", providerId = "custom", protocol = IncomingProtocol.IMAP,
        incoming = ServerEndpoint("127.0.0.1", imap, Security.NONE, email),
        outgoing = smtp?.let { ServerEndpoint("127.0.0.1", it, Security.NONE, email) }, auth = AuthKind.PASSWORD, secret = SecretRef("s"),
    )

    private fun smtp(authReply: String) = ScriptedServer(greeting = "220 fake", handler = { line ->
        when {
            line.startsWith("EHLO") -> { send("250-fake"); send("250 AUTH PLAIN") }
            line.startsWith("AUTH") -> send(authReply)
            line == "QUIT" -> { send("221 bye"); close() }
            else -> send("250 ok")
        }
    })

    @Test fun `a refused sending server is told apart from a refused mailbox`() {
        FakeImapServer().start().use { imap -> smtp("535 5.7.8 Not allowed").use { out ->
            val e = assertThrows(SendingFailedException::class.java) { runBlocking { connector.verify(account("me@example.org", imap.port, out.port)) } }
            assertEquals(true, e.serverText!!.contains("Not allowed"))
        } }
        val shut = ScriptedServer(greeting = "* OK [CAPABILITY IMAP4rev1] ready", handler = { line -> send(line.substringBefore(' ') + " NO [AUTHENTICATIONFAILED] Invalid credentials") })
        shut.use { assertThrows(AuthenticationException::class.java) { runBlocking { connector.verify(account("me@example.org", it.port, 1)) } } }
    }

    @Test fun `a working account passes the check`() {
        FakeImapServer().start().use { imap -> smtp("235 ok").use { out -> runBlocking { connector.verify(account("me@example.org", imap.port, out.port)) } } }
    }

    @Test fun `removing an account forgets its people and reminders, and nobody else's`() = runBlocking {
        val a = store.saveAccount(account("a@example.org"))
        val b = store.saveAccount(account("b@example.org"))
        suspend fun mail(acct: Account, from: String, to: String): Long {
            val box = store.upsertMailboxes(acct.id, listOf(Mailbox(accountId = acct.id, remoteId = "INBOX", name = "INBOX", role = MailboxRole.INBOX)), removeOthers = false).first()
            val h = MessageHeader(accountId = acct.id, mailboxId = box.id, uid = System.nanoTime(), messageId = "$from-${acct.id}", subject = "x", from = EmailAddress(from), to = listOf(EmailAddress(to)), receivedAt = 1_000)
            store.recordContacts(listOf(EmailAddress(from), EmailAddress(to)), sentByMe = false, at = 1_000)
            return store.insertMessages(listOf(h)).first().id
        }
        val gone = mail(a, "only-a@x.org", "copied-a@x.org")
        mail(a, "both@x.org", "a@example.org")
        val kept = mail(b, "both@x.org", "only-b@x.org")
        store.addReminder(gone, "snooze", 5_000, null)
        store.addReminder(kept, "snooze", 5_000, null)

        store.deleteAccount(a.id)
        assertNull(store.contact("only-a@x.org")); assertNull(store.contact("copied-a@x.org"))
        assertNotNull(store.contact("both@x.org")); assertNotNull(store.contact("only-b@x.org"))
        assertEquals(listOf(kept), store.dueReminders(10_000).map { it.messageId })

        store.deleteAccount(b.id)
        assertNull("the last account takes the whole address book with it", store.contact("both@x.org"))
        assertEquals(0, store.dueReminders(10_000).size)
        assertEquals(0, store.suggestContacts("", 50).size)
    }
}
