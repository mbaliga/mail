package dev.aarso.mail.discovery

import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.Security
import dev.aarso.mail.net.AuthenticationException
import dev.aarso.mail.net.CertificateException
import dev.aarso.mail.net.MailException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What setup offers in a build that is, or is not yet, registered with Google and Microsoft. */
class SignInTest {

    private val discovery = AutoDiscovery()
    private fun config(p: ProviderPreset) = discovery.fromPreset(p, "me@" + (p.domains.firstOrNull() ?: "example.com"), DiscoverySource.PRESET)
    private val none = emptySet<String>()
    private val both = setOf("google", "microsoft")

    @Test fun `gmail falls back to an app password when the build has no google registration`() {
        assertEquals(listOf(AuthKind.APP_PASSWORD), SignIn.plan(config(Providers.GMAIL), none).options)
        assertEquals(listOf(AuthKind.OAUTH2, AuthKind.APP_PASSWORD), SignIn.plan(config(Providers.GMAIL), both).options)
        assertTrue(SignIn.steps(Providers.GMAIL, AuthKind.APP_PASSWORD).any { "myaccount.google.com/apppasswords" in it })
        assertTrue("no app-password steps on the way to Google's own page", SignIn.steps(Providers.GMAIL, AuthKind.OAUTH2).isEmpty())
    }

    @Test fun `microsoft accounts are plainly unavailable without a registration, never sent to an app password`() {
        for (p in listOf(Providers.OUTLOOK, Providers.MICROSOFT_365)) {
            val plan = SignIn.plan(config(p), none)
            assertTrue(plan.options.isEmpty())
            assertTrue(plan.unavailable!!.contains("isn't registered with Microsoft yet"))
            assertTrue(plan.unavailable!!.contains(p.name))
            assertEquals(listOf(AuthKind.OAUTH2), SignIn.plan(config(p), both).options)
            assertNull(SignIn.plan(config(p), both).unavailable)
        }
    }

    @Test fun `every provider either has a way in or says why not`() {
        for (registered in listOf(none, setOf("google"), setOf("microsoft"), both)) for (p in Providers.all) {
            val plan = SignIn.plan(config(p), registered)
            assertEquals(p.id, plan.options.isEmpty(), plan.unavailable != null)
            if (AuthKind.APP_PASSWORD in plan.options) assertTrue("${p.id} explains its app password", p.setupSteps.isNotEmpty() || p.appPasswordUrl != null)
        }
    }

    @Test fun `the works-with strip shows only providers that can be signed in to`() {
        val now = SignIn.offered(none)
        assertEquals("gmail", now.first().id)
        assertFalse(now.any { it.id in setOf("outlook", "m365", "proton", "tuta", "hey") })
        assertTrue(SignIn.offered(both).map { it.id }.containsAll(listOf("outlook", "m365")))
        assertEquals("nothing listed twice", now.size, now.distinct().size)
    }

    @Test fun `an app password loses the spaces it is printed with, a normal password keeps its own`() {
        assertEquals("abcdefghijklmnop", SignIn.cleanSecret(" abcd efgh ijkl mnop\n", AuthKind.APP_PASSWORD))
        assertEquals("abcd-efgh-ijkl-mnop", SignIn.cleanSecret("abcd-efgh-ijkl-mnop ", AuthKind.APP_PASSWORD))
        assertEquals(" two words ", SignIn.cleanSecret(" two words ", AuthKind.PASSWORD))
        assertEquals("fmu1-abc", SignIn.cleanSecret("fmu1-abc\n", AuthKind.API_TOKEN))
    }

    @Test fun `failures are explained in words, with the server's own reason`() {
        val refused = SignIn.explain(AuthenticationException("Sign-in rejected", "[AUTHENTICATIONFAILED] Invalid credentials"), Providers.ICLOUD, AuthKind.APP_PASSWORD)
        assertTrue(refused, refused.startsWith("The server didn't accept that sign-in: [AUTHENTICATIONFAILED] Invalid credentials. Check that this is the app password"))
        assertTrue(SignIn.explain(SendingFailedException("smtp.x.org", "535 no", "it refused the sign-in"), null, AuthKind.PASSWORD).contains("Reading mail works"))
        assertTrue(SignIn.explain(CertificateException("Secure connection to x failed"), null, AuthKind.PASSWORD).endsWith("Nothing was sent."))
        assertEquals("Could not reach x:993", SignIn.explain(MailException("Could not reach x:993"), null, AuthKind.PASSWORD))
    }

    @Test fun `a server without encryption is never suggested`() {
        fun server(tag: String, type: String, host: String, port: Int, sock: String) =
            "<$tag type=\"$type\"><hostname>$host</hostname><port>$port</port><socketType>$sock</socketType><username>%EMAILADDRESS%</username><authentication>password-cleartext</authentication></$tag>"
        val xml = "<clientConfig version=\"1.1\"><emailProvider id=\"x\">" +
            server("incomingServer", "imap", "plain.example.com", 143, "plain") + server("incomingServer", "imap", "imap.example.com", 993, "SSL") +
            server("outgoingServer", "smtp", "plain.example.com", 25, "plain") + "</emailProvider></clientConfig>"
        val r = discovery.parseClientConfig(xml, "a@example.com", DiscoverySource.ISPDB)
        assertEquals(listOf("imap.example.com"), r.map { it.incoming!!.host })
        assertNull(r.single().smtp)
    }

    @Test fun `guessed servers are kept only if they answer, on the sending port that does`() = runBlocking {
        fun guess(host: String) = DiscoveredConfig(DiscoverySource.GUESS, null, dev.aarso.mail.model.IncomingProtocol.IMAP,
            ServerTemplate(host, 993, Security.SSL_TLS), ServerTemplate("smtp.example.com", 465, Security.SSL_TLS), null, "a", listOf(AuthKind.PASSWORD))
        val preset = config(Providers.POSTEO)
        val asked = java.util.Collections.synchronizedList(ArrayList<String>())
        val out = discovery.confirmGuesses(listOf(preset, guess("imap.example.com"), guess("mail.example.com"))) { s ->
            asked += "${s.host}:${s.port}"
            s.host == "mail.example.com" || s.port == 587
        }
        assertEquals(listOf("posteo.de", "mail.example.com"), out.map { it.incoming!!.host })
        assertEquals(ServerTemplate("smtp.example.com", 587, Security.STARTTLS), out.last().smtp)
        assertFalse("known servers are not probed", asked.any { it.startsWith("posteo") })
    }
}
