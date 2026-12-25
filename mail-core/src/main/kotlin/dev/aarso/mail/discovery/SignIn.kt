package dev.aarso.mail.discovery

import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.net.AuthenticationException
import dev.aarso.mail.net.CertificateException

/**
 * What the setup screen may offer for a set of servers, in *this* build.
 *
 * Google and Microsoft sign-in work only once the app itself is registered with each company, which
 * a build either has or does not. Offering the button anyway ends in an error page nobody can act
 * on, so a method that cannot work is left out here, and when nothing is left the person is told
 * why before they type a password that could never be accepted.
 */
data class SignInPlan(
    /** Methods that can work, best first. Empty when [unavailable] says why. */
    val options: List<AuthKind>,
    val unavailable: String? = null,
)

object SignIn {

    /** [registered]: the OAuth providers this build is registered with ("google", "microsoft"). */
    fun plan(config: DiscoveredConfig, registered: Set<String>): SignInPlan {
        val p = config.preset
        if (p != null && !p.supported) return SignInPlan(emptyList(), p.unsupportedReason ?: "${p.name} doesn't allow other mail apps.")
        val all = config.auth.ifEmpty { listOf(AuthKind.PASSWORD) }.distinct()
        val options = all.filter { it != AuthKind.OAUTH2 || config.oauthProvider in registered }
        if (options.isNotEmpty()) return SignInPlan(options)
        val name = p?.name ?: config.displayName
        return SignInPlan(
            emptyList(),
            if (config.oauthProvider == "microsoft") "Microsoft lets mail apps in only through its own sign-in page, and this version of the app isn't registered with Microsoft yet. $name accounts can't be added for now."
            else "$name accepts only a sign-in method this app doesn't have, so the account can't be added for now.",
        )
    }

    /** Providers to show under "Works with": the well-known ones first, only those that can be signed in to in this build. */
    fun offered(registered: Set<String>): List<ProviderPreset> =
        (Providers.featured + Providers.all.filter { it !in Providers.featured }).filter { p ->
            p.supported && p.auth.any { it != AuthKind.OAUTH2 || p.oauthProvider in registered }
        }

    /** The provider's instructions that apply to [auth]: app-password steps are no use to someone on a consent screen. */
    fun steps(preset: ProviderPreset?, auth: AuthKind): List<String> = when {
        preset == null -> emptyList()
        auth == AuthKind.OAUTH2 && preset.auth.any { it != AuthKind.OAUTH2 } -> emptyList()
        else -> preset.setupSteps
    }

    /** Google prints app passwords as "abcd efgh ijkl mnop"; pasted with its spaces it is refused. */
    fun cleanSecret(raw: String, auth: AuthKind): String {
        val joined = raw.filterNot { it.isWhitespace() }
        return when (auth) {
            AuthKind.APP_PASSWORD -> if (joined.length == 16) joined else raw.trim()
            AuthKind.API_TOKEN -> joined
            else -> raw
        }
    }

    /** One sentence (or two) a person can act on, for a sign-in that did not work. */
    fun explain(e: Throwable, preset: ProviderPreset?, auth: AuthKind): String = when (e) {
        is SendingFailedException -> e.message + if (e.serverText != null) " (${e.serverText})" else ""
        is AuthenticationException -> {
            val hint = when {
                auth == AuthKind.APP_PASSWORD -> " Check that this is the app password, not your usual one, and that it was copied whole."
                auth == AuthKind.API_TOKEN -> " Check that the token was copied whole and may read and send mail."
                auth == AuthKind.PASSWORD && preset?.setupSteps?.isNotEmpty() == true -> " Check the password, and the steps above."
                auth == AuthKind.PASSWORD -> " Check the address and password. Some providers want an app password for mail apps instead."
                else -> ""
            }
            "The server didn't accept that sign-in" + (e.serverText?.trim()?.trimEnd('.')?.takeIf { it.isNotEmpty() }?.let { ": $it." } ?: ".") + hint
        }
        is CertificateException -> (e.message ?: "The secure connection failed") + ". Nothing was sent."
        else -> e.message ?: "Couldn't connect"
    }
}

/** Reading works and sending does not: said apart, because the fix is a different server or password. */
class SendingFailedException(host: String, val serverText: String?, reason: String) :
    dev.aarso.mail.net.MailException("Reading mail works, but the sending server ($host) said no: $reason")
