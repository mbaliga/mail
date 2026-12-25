package dev.aarso.mail.ai

import dev.aarso.mail.digest.Digest
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.model.RuleAction
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The promises the privacy policy makes about cloud models, one test each. */
class PrivacyTest {

    private class Cloud(private val answer: String = "fine, thanks", private val pieces: List<String>? = null) : LlmEngine {
        override val id = "cloud"; override val label = "cloud"; override val onDevice = false
        override val maxInputTokens = 8000; override val supportsStructuredOutput = false
        val seen = ArrayList<LlmRequest>()
        override suspend fun availability() = Availability.Ready
        override suspend fun generate(request: LlmRequest): LlmResponse { seen += request; return LlmResponse(answer, id, false, 1, 1) }
        override fun stream(request: LlmRequest): Flow<String> { seen += request; return (pieces ?: listOf(answer)).asFlow() }
    }

    private fun ai(cloud: Cloud, change: (AiSettings) -> AiSettings = { it }) =
        MailAi(Intelligence({ listOf(cloud) }, { change(AiSettings(cloudEngineId = "cloud", cloudTasks = AiTask.entries.toSet())) }))

    private fun mail(id: Long, category: Category = Category.PEOPLE, account: Long = 1) =
        MessageHeader(id = id, accountId = account, mailboxId = 1, subject = "s$id", from = EmailAddress("p$id@x.org"), category = category, preview = "hello", receivedAt = id)

    @Test fun `translate keeps protected categories and accounts on the phone`() = runBlocking {
        val cloud = Cloud()
        for (c in listOf(Category.FINANCE, Category.SECURITY, Category.OTP)) assertNull(ai(cloud).translate(mail(1, c), "Ihr Kontostand", "English"))
        assertNull(ai(cloud) { it.copy(neverCloudAccounts = setOf(7L)) }.translate(mail(1, account = 7), "Hallo", "English"))
        assertTrue("nothing was sent", cloud.seen.isEmpty())
        assertNotNull(ai(cloud).translate(mail(1), "Hallo", "English"))
    }

    @Test fun `rewriting and drafting follow the account they are written from and the mail they answer`() = runBlocking {
        val cloud = Cloud()
        val guarded = ai(cloud) { it.copy(neverCloudAccounts = setOf(7L)) }
        assertNull(guarded.rewrite("text", RewriteStyle.SHORTER, Sensitivity(accountId = 7)))
        assertNull(guarded.rewrite("text", RewriteStyle.SHORTER, Sensitivity.of(Sensitivity(accountId = 1), Sensitivity(Category.FINANCE, 1))))
        assertNull(guarded.draft("say yes", null, "Me", accountId = 7))
        assertTrue(guarded.draftStream("say yes", null, "Me", accountId = 7).toList().isEmpty())
        assertTrue(cloud.seen.isEmpty())
        assertNotNull(guarded.rewrite("text", RewriteStyle.SHORTER, Sensitivity(accountId = 1)))
    }

    @Test fun `one protected message keeps a whole conversation or briefing on the phone`() = runBlocking {
        val cloud = Cloud("• a long enough summary of it all")
        assertNull(ai(cloud).threadSummary(listOf(mail(1) to null, mail(2, Category.SECURITY) to null)))
        val digest = Digest(total = 2, unread = 2, windowStart = 0, tabs = emptyList())
        assertNull(ai(cloud).briefing("Hello", digest, "today", "on Gmail", listOf(mail(1), mail(2, Category.OTP))).second)
        assertTrue(cloud.seen.isEmpty())
        assertNotNull(ai(cloud).threadSummary(listOf(mail(1) to null, mail(2) to null)))
    }

    @Test fun `sentences for searches and rules are redacted too, and the rule gets the real address back`() = runBlocking {
        val cloud = Cloud("""{"name":"From <email1>","query":"from:<email1>","trigger":"new_mail","interval_minutes":60,"actions":[{"type":"forward","value":"<email2>"}]}""")
        val rule = ai(cloud).toRule("forward mail from ada@example.org to bob@example.org")!!.value
        assertFalse(cloud.seen.single().prompt.contains("example.org"))
        assertEquals("from:ada@example.org", rule.query); assertEquals("From ada@example.org", rule.name)
        assertEquals(listOf<RuleAction>(RuleAction.Forward("bob@example.org")), rule.actions)
        val q = Cloud("""{"query":"from:<email1> has:attachment"}""")
        assertEquals("from:ada@example.org has:attachment", ai(q).toQuery("files from ada@example.org", "2026-12-22")!!.value)
    }

    @Test fun `a placeholder cut in two by streaming still comes back as the original`() = runBlocking {
        val cloud = Cloud(pieces = listOf("Write to <em", "ail", "1", "> or <", "b> if 1 <", " 2. Bye <email"))
        val out = ai(cloud).draftStream("tell ada@example.org", null, "Me").toList().joinToString("")
        assertEquals("Write to ada@example.org or <b> if 1 < 2. Bye <email", out)
    }

    @Test fun `mail text is never sent unencrypted to a server on the internet`() = runBlocking {
        fun at(url: String) = CloudEngineFactory.create(CloudEngineConfig("c", "custom", CloudKind.OPENAI_COMPATIBLE, "c", "m", url, "k"), null)
        assertTrue(at("http://models.example.com/v1").availability() is Availability.Unavailable)
        assertTrue(at("https://").availability() is Availability.Unavailable)
        assertEquals(Availability.Ready, at("https://models.example.com/v1").availability())
        assertEquals(Availability.Ready, at("http://192.168.1.10:11434/v1").availability())
    }
}
