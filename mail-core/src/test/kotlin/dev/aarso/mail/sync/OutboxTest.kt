package dev.aarso.mail.sync

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import dev.aarso.mail.ScriptedServer
import dev.aarso.mail.intel.HeuristicAnalyzer
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.Draft
import dev.aarso.mail.model.DraftAttachment
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.Mailbox
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import dev.aarso.mail.rules.AutoReplyLimit
import dev.aarso.mail.store.MailStore
import dev.aarso.mail.store.OutboxState
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

/** A message is never lost and never sent twice, whatever the connection, the server or the phone does meanwhile. */
class OutboxTest {

    /** What the sending server does with the message once it has all of it. */
    private enum class Answer { TAKES_IT, HANGS_UP, TRY_LATER, REFUSES }

    private lateinit var dir: File
    private lateinit var store: MailStore
    private var now = 1_793_793_600_000L
    private val clock = Clock { now }
    private val taken = ArrayList<String>()
    private val secrets = object : SecretStore {
        override suspend fun get(ref: SecretRef) = "pw"
        override suspend fun put(ref: SecretRef, value: String) = Unit
        override suspend fun delete(ref: SecretRef) = Unit
    }
    private val tokens = object : TokenProvider { override suspend fun accessToken(account: Account, forceRefresh: Boolean) = "unused" }
    private val connector get() = AccountConnector(secrets, tokens)
    private var files: AttachmentLoader = AttachmentLoader { "a,b\n".toByteArray() }
    private val outbox get() = Outbox(store, connector, MailActions(store), { files.load(it) }, clock)

    @Before fun setUp() {
        dir = createTempDir("mailoutbox")
        store = MailStore(BundledSQLiteDriver(), File(dir, "mail.db").absolutePath)
    }

    @After fun tearDown() { store.close(); dir.deleteRecursively() }

    private fun account(protocol: IncomingProtocol = IncomingProtocol.POP3) = runBlocking {
        store.saveAccount(Account(email = "me@example.org", displayName = "Me", providerId = "custom", protocol = protocol,
            incoming = ServerEndpoint("127.0.0.1", 1, Security.NONE, "me"), outgoing = ServerEndpoint("127.0.0.1", 1, Security.NONE, "me"),
            auth = AuthKind.PASSWORD, secret = SecretRef("acct")))
    }

    private fun draft(a: Account, subject: String = "Keys") =
        Draft(accountId = a.id, from = EmailAddress("me@example.org"), to = listOf(EmailAddress("priya@example.net")), subject = subject, textBody = "Under the mat")

    private fun smtp(answer: Answer) = ScriptedServer(greeting = "220 ready", handler = { line ->
        when {
            line.startsWith("EHLO") -> { send("250-here"); send("250 AUTH PLAIN") }
            line.startsWith("AUTH") -> send("235 ok")
            line.startsWith("DATA") -> {
                send("354 go")
                val message = generateSequence { readLine() }.takeWhile { it != "." }.joinToString("\n")
                if (answer == Answer.TAKES_IT || answer == Answer.HANGS_UP) taken += message
                when (answer) {
                    Answer.TAKES_IT -> send("250 queued")
                    Answer.HANGS_UP -> close()
                    Answer.TRY_LATER -> send("451 later")
                    Answer.REFUSES -> send("554 no")
                }
            }
            line.startsWith("QUIT") -> { send("221 bye"); close() }
            else -> send("250 ok")
        }
    })

    /** One run of the outbox against a sending server that behaves as told, and a mailbox server if there is one. */
    private fun run(answer: Answer, imap: FakeImapServer? = null): SendResult = runBlocking {
        val out = smtp(answer)
        val box = imap?.start()
        try {
            val a = store.accounts().single()
            store.saveAccount(a.copy(outgoing = a.outgoing!!.copy(port = out.port), incoming = a.incoming!!.copy(port = box?.port ?: 1)))
            outbox.sendDue()
        } finally { out.close(); box?.close() }
    }

    private fun rows() = runBlocking { store.outbox() }
    private fun messageId(message: String) = message.lines().first { it.startsWith("Message-ID:") }

    @Test fun `a message with no answer from the server is not sent again by itself`() = runBlocking {
        outbox.queue(draft(account()), 0)
        run(Answer.HANGS_UP)
        assertEquals("UNSURE", rows().single().state)
        repeat(3) { now += 24 * 3_600_000L; run(Answer.TAKES_IT) }
        assertEquals("it went to the server once", 1, taken.size)

        assertTrue(outbox.sendAgain(rows().single().id))
        run(Answer.TAKES_IT)
        assertEquals(2, taken.size)
        assertEquals("the same message, recognisable as such", messageId(taken[0]), messageId(taken[1]))
        assertEquals(emptyList<Any>(), rows())
    }

    @Test fun `a message the server put off is tried again under the same id`() = runBlocking {
        outbox.queue(draft(account()), 0)
        run(Answer.TRY_LATER)
        val waiting = rows().single()
        assertEquals("QUEUED", waiting.state)
        now += 3_600_000L
        run(Answer.TAKES_IT)
        assertTrue(taken.single().contains(waiting.messageId!!))
    }

    @Test fun `what a stopped app left halfway is settled at the next start`() = runBlocking {
        val a = account()
        val (preparing, sending) = outbox.queue(draft(a, "one"), 0) to outbox.queue(draft(a, "two"), 0)
        store.claimOutgoing(preparing, "one@example.org")
        store.setOutboxState(sending, OutboxState.SENDING)
        assertNull("it cannot be edited while it may be on its way", outbox.recall(sending))
        assertEquals(listOf(sending), outbox.recover().map { it.id })
        assertEquals(mapOf(preparing to "QUEUED", sending to "UNSURE"), rows().associate { it.id to it.state })
        assertEquals("said once", 0, outbox.recover().size)
        assertEquals("two", outbox.recall(sending)!!.subject)
    }

    @Test fun `a message that turns up on the server was sent`() = runBlocking {
        val a = account(IncomingProtocol.IMAP)
        outbox.queue(draft(a), 0)
        run(Answer.HANGS_UP)
        val id = rows().single().messageId!!
        val boxes = store.upsertMailboxes(a.id, listOf(Mailbox(accountId = a.id, remoteId = "Drafts", name = "Drafts", role = MailboxRole.DRAFTS), Mailbox(accountId = a.id, remoteId = "Sent", name = "Sent", role = MailboxRole.SENT)), removeOthers = true)
        fun copyIn(role: MailboxRole) = runBlocking { store.insertMessages(listOf(MessageHeader(accountId = a.id, mailboxId = boxes.first { it.role == role }.id, uid = 4, messageId = id, threadKey = "t", subject = "Keys"))) }
        copyIn(MailboxRole.DRAFTS)
        outbox.recover()
        assertEquals("a draft proves nothing", 1, rows().size)
        copyIn(MailboxRole.SENT)
        outbox.recover()
        assertEquals(emptyList<Any>(), rows())
    }

    @Test fun `a file that cannot be read stops the message at once, and it can be edited`() = runBlocking {
        val a = account()
        files = AttachmentLoader { throw SecurityException("no longer allowed") }
        val id = outbox.queue(draft(a).copy(attachments = listOf(DraftAttachment("content://gone", "lease.pdf", "application/pdf", 9))), 0)
        val other = outbox.queue(draft(a, "The next one"), 0)
        val result = run(Answer.TAKES_IT)
        assertTrue(result.failed.single().second, result.failed.single().second.contains("lease.pdf"))
        assertEquals("the ones behind it still go", 1, taken.size)
        assertEquals(listOf(id), rows().map { it.id })
        val back = outbox.recall(id)!!
        assertEquals("Under the mat", store.draft(back.id)!!.textBody)
        assertEquals(emptyList<Any>(), rows())
        assertNull(outbox.recall(other))
    }

    @Test fun `a refused message can be edited or discarded`() = runBlocking {
        val a = account()
        val first = outbox.queue(draft(a), 0)
        assertEquals("no", run(Answer.REFUSES).failed.single().second)
        assertNotNull(outbox.recall(first))
        val second = outbox.queue(draft(a), 0)
        run(Answer.REFUSES)
        assertTrue(outbox.discard(second))
        assertEquals(emptyList<Any>(), rows())
    }

    @Test fun `the copy for Sent is filed later when it cannot be filed now`() = runBlocking {
        val server = FakeImapServer().apply { refuseAppend = true }
        val a = account(IncomingProtocol.IMAP)
        store.upsertMailboxes(a.id, listOf(Mailbox(accountId = a.id, remoteId = "Sent", name = "Sent", role = MailboxRole.SENT)), removeOthers = true)
        val id = outbox.queue(draft(a), 0)
        assertEquals(1, run(Answer.TAKES_IT, server).sent)
        assertEquals("FILING", rows().single().state)
        assertNull("it has gone, so there is nothing to take back", outbox.recall(id))
        assertFalse(outbox.sendAgain(id))
        server.refuseAppend = false
        now += 3_600_000L
        run(Answer.TAKES_IT, server)
        assertEquals("sent once", 1, taken.size)
        assertTrue(String(server.boxes.getValue("Sent").messages.single().raw).contains(messageId(taken.single())))
        assertEquals(emptyList<Any>(), rows())
    }

    @Test fun `a server without a Sent folder gets one`() = runBlocking {
        val server = FakeImapServer().apply { boxes.remove("Sent") }
        outbox.queue(draft(account(IncomingProtocol.IMAP)), 0)
        run(Answer.TAKES_IT, server)
        assertEquals(1, server.boxes.getValue("Sent").messages.size)
    }

    @Test fun `with POP3 the copy stays on the phone, attachments included`() = runBlocking {
        val a = account()
        outbox.queue(draft(a).copy(attachments = listOf(DraftAttachment("x", "zahlen.csv", "text/csv", 4))), 0)
        run(Answer.TAKES_IT)
        val copy = store.queryHeaders("mb.role = 'SENT'", emptyList()).single()
        assertEquals("Keys", copy.subject)
        assertTrue(store.body(copy.id)!!.text!!.contains("Under the mat"))
        val sync = MailSync(store, connector, HeuristicAnalyzer(), clock)
        assertEquals("a,b", String(sync.fetchPart(copy.id, copy.parts.single())!!).trim())
        assertNotNull(sync.fetchRaw(copy.id))
        store.forgetOlder(a.id, now + 1)
        assertNotNull("the only copy there is", store.header(copy.id))
    }

    @Test fun `a reply written by a rule says so, and goes to a person once a day`() = runBlocking {
        val a = account()
        outbox.queue(draft(a).copy(automatic = true), 0)
        run(Answer.TAKES_IT)
        assertTrue(taken.single().lines().contains("Auto-Submitted: auto-replied"))
        val limit = AutoReplyLimit(store, clock)
        assertTrue(limit.allow(a.id, "Ann@example.net"))
        assertFalse(limit.allow(a.id, "ann@example.net"))
        assertTrue(limit.allow(a.id, "bob@example.net"))
        now += 25 * 3_600_000L
        assertTrue(limit.allow(a.id, "ann@example.net"))
    }

    @Test fun `a store from the first release opens, even when its update was cut short`() = runBlocking {
        val a = account()
        val id = store.enqueueOutgoing(draft(a), 0, 0)
        store.setOutboxState(id, OutboxState.SENDING)
        store.close()
        val path = File(dir, "mail.db").absolutePath
        BundledSQLiteDriver().open(path).use { c ->
            fun run(sql: String) = c.prepare(sql).use { it.step() }
            run("ALTER TABLE outbox DROP COLUMN raw"); run("ALTER TABLE mailbox DROP COLUMN filled_since"); run("DROP TABLE local_raw"); run("PRAGMA user_version = 4")
        }
        store = MailStore(BundledSQLiteDriver(), path)
        assertEquals(listOf(id), outbox.recover().map { it.id })
        assertEquals("UNSURE", rows().single().state)
        assertEquals(emptyList<Any>(), store.mailboxes(a.id))
    }

    @Test fun `over JMAP too, no answer means it is not sent again`() = runBlocking {
        val submits = java.util.concurrent.atomic.AtomicInteger()
        MockWebServer().use { web ->
            web.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val base = web.url("/").toString().trimEnd('/')
                    val body = request.body.readUtf8()
                    return when {
                        request.path == "/session" -> MockResponse().setBody("""{"apiUrl":"$base/api","uploadUrl":"$base/up/{accountId}","downloadUrl":"$base/dl","eventSourceUrl":"$base/ev",
                            "capabilities":{"urn:ietf:params:jmap:core":{},"urn:ietf:params:jmap:mail":{},"urn:ietf:params:jmap:submission":{}},
                            "accounts":{"a1":{"name":"me"}},"primaryAccounts":{"urn:ietf:params:jmap:mail":"a1","urn:ietf:params:jmap:submission":"a1"},"username":"me","state":"1"}""")
                        request.path!!.startsWith("/up/") -> MockResponse().setBody("""{"blobId":"b1"}""")
                        body.contains("EmailSubmission/set") -> { submits.incrementAndGet(); MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST) }
                        body.contains("Identity/get") -> MockResponse().setBody("""{"methodResponses":[["Identity/get",{"list":[{"id":"i1","name":"Me","email":"me@example.org"}]},"i"]]}""")
                        else -> MockResponse().setResponseCode(500)
                    }
                }
            }
            val a = store.saveAccount(account(IncomingProtocol.JMAP).copy(outgoing = null, jmapSessionUrl = web.url("/session").toString()))
            store.upsertMailboxes(a.id, listOf(Mailbox(accountId = a.id, remoteId = "d", name = "Drafts", role = MailboxRole.DRAFTS)), removeOthers = true)
            outbox.queue(draft(a), 0)
            assertEquals(1, outbox.sendDue().unsure.size)
            now += 24 * 3_600_000L
            outbox.sendDue()
        }
        assertEquals(1, submits.get())
        assertEquals("UNSURE", rows().single().state)
    }
}
