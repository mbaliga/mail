package dev.aarso.mail.net

import dev.aarso.mail.model.Security
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** Unencrypted traffic stays on the person's own network. */
class LocalNetworkTest {

    @Test fun `own network, by address or by name`() {
        for (h in listOf("127.0.0.1", "10.0.2.2", "192.168.1.10", "172.16.5.4", "169.254.1.1", "100.101.102.103", "::1", "[fd12::1]", "fe80::1", "localhost", "nas", "nas.local", "box.lan"))
            assertTrue(h, LocalNetwork.isLocalHost(h))
        for (h in listOf("8.8.8.8", "172.32.0.1", "100.128.0.1", "2001:4860:4860::8888", "example.com", "imap.gmail.com", "10.example.com", "local.example.com", "192.168.1.10.example.com", ""))
            assertFalse(h, LocalNetwork.isLocalHost(h))
    }

    @Test fun `a plaintext mail connection to the internet is refused before it is opened`() {
        // An address reserved for documentation (RFC 5737): nothing answers there, and nothing is asked to.
        val e = assertThrows(InsecureConnectionException::class.java) { TransportFactory.DEFAULT.open("203.0.113.5", 143, Security.NONE, 500, 500) }
        assertTrue(e.message!!.contains("Choose TLS or STARTTLS"))
    }

    @Test fun `http requests go nowhere but the own network`() {
        val http = OkHttpClient.Builder().addInterceptor(CleartextGuard).build()
        val e = assertThrows(IOException::class.java) { http.newCall(Request.Builder().url("http://example.com/").build()).execute() }
        assertEquals(CleartextGuard.MESSAGE, e.message)
        MockWebServer().use { s ->
            s.enqueue(MockResponse().setBody("ok")); s.start()
            http.newCall(Request.Builder().url("http://127.0.0.1:${s.port}/").build()).execute().use { assertEquals("ok", it.body!!.string()) }
        }
    }
}
