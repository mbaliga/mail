package dev.aarso.mail.it

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import dev.aarso.mail.intel.HeuristicAnalyzer
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.Draft
import dev.aarso.mail.model.DraftAttachment
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.Identity
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import dev.aarso.mail.net.AuthenticationException
import dev.aarso.mail.net.CertificateException
import dev.aarso.mail.net.SocketTransportFactory
import dev.aarso.mail.net.TransportFactory
import dev.aarso.mail.sieve.ManageSieveClient
import dev.aarso.mail.store.MailStore
import dev.aarso.mail.sync.AccountConnector
import dev.aarso.mail.sync.AttachmentLoader
import dev.aarso.mail.sync.MailActions
import dev.aarso.mail.sync.MailSync
import dev.aarso.mail.sync.Outbox
import dev.aarso.mail.sync.SecretStore
import dev.aarso.mail.sync.TokenProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.security.KeyStore
import java.security.cert.CertificateFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory

/**
 * The mail engine against a real server (Dovecot) instead of our own idea of one. Runs when
 * MAIL_DOVECOT names the directory `scripts/dovecot-test-server.sh start` was given; CI does that.
 */
class RealServerTest {

    private val home = System.getenv("MAIL_DOVECOT")
    private lateinit var dir: File
    private lateinit var store: MailStore
    private lateinit var trusting: TransportFactory
    private val secrets = object : SecretStore {
        val map = hashMapOf("s" to "correct horse")
        override suspend fun get(ref: SecretRef) = map[ref.key]
        override suspend fun put(ref: SecretRef, value: String) { map[ref.key] = value }
        override suspend fun delete(ref: SecretRef) { map.remove(ref.key) }
    }
    private val tokens = object : TokenProvider { override suspend fun accessToken(account: Account, forceRefresh: Boolean) = "unused" }
    private val me = "ada@example.test"

    @Before fun open() {
        assumeTrue("MAIL_DOVECOT is not set", home != null)
        dir = Files.createTempDirectory("real").toFile()
        store = MailStore(BundledSQLiteDriver(), File(dir, "m.db").absolutePath)
        // Trust exactly the certificate the test server made; host names are still checked.
        val cert = File(home, "tls/cert.pem").inputStream().use { CertificateFactory.getInstance("X.509").generateCertificate(it) }
        val ks = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(null); setCertificateEntry("test", cert) }
        val tm = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(ks) }
        trusting = SocketTransportFactory(SSLContext.getInstance("TLS").apply { init(null, tm.trustManagers, null) }.socketFactory)
    }

    @After fun close() { if (home != null) { store.close(); dir.deleteRecursively() } }

    private fun account(protocol: IncomingProtocol = IncomingProtocol.IMAP, port: Int = 10993, security: Security = Security.SSL_TLS, out: Int = 10587, outSecurity: Security = Security.STARTTLS) = Account(
        email = me, displayName = "Ada", providerId = "custom", protocol = protocol,
        incoming = ServerEndpoint("localhost", port, security, me), outgoing = ServerEndpoint("localhost", out, outSecurity, me),
        auth = AuthKind.PASSWORD, secret = SecretRef("s"), identities = listOf(Identity(EmailAddress(me, "Ada"), isDefault = true)),
    )

    @Test fun `sign-in works over TLS and STARTTLS, and a wrong password is said to be one`() = runBlocking {
        val c = AccountConnector(secrets, tokens, trusting)
        c.verify(account())
        c.verify(account(port = 10143, security = Security.STARTTLS, out = 10465, outSecurity = Security.SSL_TLS))
        c.verify(account(IncomingProtocol.POP3, port = 10995))
        c.verify(account(IncomingProtocol.POP3, port = 10110, security = Security.STARTTLS))
        secrets.map["s"] = "wrong"
        for (a in listOf(account(), account(IncomingProtocol.POP3, port = 10995))) {
            assertThrows(AuthenticationException::class.java) { runBlocking { c.verify(a) } }
        }
    }

    @Test fun `a certificate nobody vouches for is refused`() {
        val c = AccountConnector(secrets, tokens, TransportFactory.DEFAULT)
        assertThrows(CertificateException::class.java) { runBlocking { c.verify(account()) } }
        assertThrows(CertificateException::class.java) { runBlocking { c.verify(account(port = 10143, security = Security.STARTTLS)) } }
    }

    @Test fun `send, receive, read, act and see it on the server`() = runBlocking {
        val connector = AccountConnector(secrets, tokens, trusting)
        val sync = MailSync(store, connector, HeuristicAnalyzer())
        val actions = MailActions(store)
        val outbox = Outbox(store, connector, actions, AttachmentLoader { "numbers, 1, 2\n".toByteArray() })
        val acct = store.saveAccount(account())
        assertNull(sync.sync(acct).error)

        val subject = "Übergabe ${System.nanoTime()}"
        outbox.queue(
            Draft(accountId = acct.id, from = EmailAddress(me, "Ada"), to = listOf(EmailAddress(me)), subject = subject,
                textBody = "Grüße aus Köln.\n.a line that starts with a dot\n", attachments = listOf(DraftAttachment(uri = "x", fileName = "zahlen.csv", mimeType = "text/csv", size = 14))),
            undoSeconds = 0,
        )
        val sent = outbox.sendDue()
        assertTrue(sent.failed.toString(), sent.failed.isEmpty())

        assertNull(sync.sync(acct).error)
        val inbox = store.mailboxByRole(acct.id, MailboxRole.INBOX)!!
        val got = store.queryHeaders("m.mailbox_id = ? AND m.subject = ?", listOf(inbox.id, subject)).single()
        val body = sync.fetchBody(got.id)!!
        assertTrue(body.text!!, body.text!!.contains("Grüße aus Köln.") && body.text!!.contains("\n.a line that starts with a dot"))
        val part = (body.attachments.ifEmpty { got.parts }).single { it.isAttachment }
        assertEquals("zahlen.csv", part.fileName)
        assertEquals("numbers, 1, 2", String(sync.fetchPart(got.id, part)!!).trim())
        assertEquals("a copy is in Sent", 1, store.queryHeaders("mb.role = 'SENT' AND m.subject = ?", listOf(subject)).size)

        actions.star(listOf(got.id)); actions.archive(listOf(got.id))
        sync.flushOps(acct)

        // A second phone, starting from nothing, sees what the first one did.
        val other = MailStore(BundledSQLiteDriver(), File(dir, "other.db").absolutePath)
        try {
            val a2 = other.saveAccount(account())
            assertNull(MailSync(other, connector, HeuristicAnalyzer()).sync(a2).error)
            val there = other.queryHeaders("mb.role = 'ARCHIVE' AND m.subject = ?", listOf(subject)).single()
            assertTrue(there.isFlagged)
            assertEquals(0, other.queryHeaders("mb.role = 'INBOX' AND m.subject = ?", listOf(subject)).size)
        } finally { other.close() }
    }

    @Test fun `an idle connection hears new mail by itself`() = runBlocking {
        val connector = AccountConnector(secrets, tokens, trusting)
        val sync = MailSync(store, connector, HeuristicAnalyzer())
        val acct = store.saveAccount(account())
        assertNull(sync.sync(acct).error)
        var on = true
        val push = async(Dispatchers.IO) { runCatching { sync.push(acct) { on } } }
        delay(1_500)
        val subject = "ping ${System.nanoTime()}"
        val outbox = Outbox(store, connector, MailActions(store), AttachmentLoader { ByteArray(0) })
        outbox.queue(Draft(accountId = acct.id, from = EmailAddress(me), to = listOf(EmailAddress(me)), subject = subject, textBody = "hello"), 0)
        assertTrue(outbox.sendDue().failed.isEmpty())
        withTimeout(20_000) { while (store.queryHeaders("mb.role = 'INBOX' AND m.subject = ?", listOf(subject)).isEmpty()) delay(100) }
        on = false
        push.cancel()
    }

    @Test fun `pop3 fetches the same mail`() = runBlocking {
        val connector = AccountConnector(secrets, tokens, trusting)
        val acct = store.saveAccount(account(IncomingProtocol.POP3, port = 10995))
        val outbox = Outbox(store, connector, MailActions(store), AttachmentLoader { ByteArray(0) })
        val subject = "pop ${System.nanoTime()}"
        outbox.queue(Draft(accountId = acct.id, from = EmailAddress(me), to = listOf(EmailAddress(me)), subject = subject, textBody = "hello"), 0)
        assertTrue(outbox.sendDue().failed.isEmpty())
        assertNull(MailSync(store, connector, HeuristicAnalyzer()).sync(acct).error)
        assertEquals(1, store.queryHeaders("mb.role = 'INBOX' AND m.subject = ?", listOf(subject)).size)
    }

    @Test fun `the server takes, checks and lists a rule script`() {
        val c = ManageSieveClient.connect(trusting, "localhost", 14190, me, "correct horse")
        c.use {
            val script = "require [\"fileinto\"];\r\nif header :contains \"subject\" \"é \\\"quoted\\\"\" { fileinto \"Archive\"; }\r\n"
            it.checkScript(script)
            it.putScript("ygm-test", script)
            it.setActive("ygm-test")
            assertTrue(it.listScripts().any { s -> s.name == "ygm-test" && s.active })
            assertEquals(script, it.getScript("ygm-test"))
            assertThrows(Exception::class.java) { it.putScript("ygm-bad", "this is not sieve") }
            it.setActive("")
            it.deleteScript("ygm-test")
        }
    }
}
