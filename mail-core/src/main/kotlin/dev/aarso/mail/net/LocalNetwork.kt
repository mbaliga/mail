package dev.aarso.mail.net

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress

/**
 * The one place that decides where unencrypted traffic may go: this device and the person's own
 * network (a mail bridge, an Ollama server), and nowhere else. Android's network security config
 * cannot express an address range, so the rule lives here and every connection goes through it.
 */
object LocalNetwork {

    /** Loopback, link-local, private (RFC 1918), carrier/VPN (RFC 6598) and unique-local IPv6 addresses. */
    fun isLocal(a: InetAddress): Boolean {
        if (a.isLoopbackAddress || a.isLinkLocalAddress || a.isSiteLocalAddress) return true
        val b = a.address
        return when (a) {
            is Inet4Address -> (b[0].toInt() and 0xFF) == 100 && (b[1].toInt() and 0xC0) == 64
            is Inet6Address -> (b[0].toInt() and 0xFE) == 0xFC
            else -> false
        }
    }

    /**
     * The same question for a host name, without looking it up: an address literal is judged as above;
     * a name counts only if it cannot belong to the public internet (`localhost`, `nas`, `nas.local`).
     */
    fun isLocalHost(host: String): Boolean {
        val h = host.trim().trim('[', ']').trimEnd('.').lowercase()
        if (h.isEmpty()) return false
        // Only digits, dots, hex and colons can be a literal: getByName never reaches DNS for these.
        if (h.contains(':') || IPV4.matches(h)) return runCatching { isLocal(InetAddress.getByName(h)) }.getOrDefault(false)
        if (h == "localhost" || !h.contains('.')) return true
        return SUFFIXES.any { h.endsWith(it) }
    }

    private val IPV4 = Regex("\\d{1,3}(\\.\\d{1,3}){3}")
    private val SUFFIXES = listOf(".localhost", ".local", ".lan", ".home.arpa", ".internal")
}

/** Refuses any `http://` request that would leave the person's own network. Added to every HTTP client in the app. */
object CleartextGuard : Interceptor {
    const val MESSAGE = "That address isn't encrypted. Use https://, or http:// only for a computer on your own network."

    fun allows(scheme: String, host: String): Boolean = scheme.equals("https", true) || LocalNetwork.isLocalHost(host)

    override fun intercept(chain: Interceptor.Chain): Response {
        val u = chain.request().url
        if (!allows(u.scheme, u.host)) throw IOException(MESSAGE)
        return chain.proceed(chain.request())
    }
}
