@file:OptIn(ExperimentalLayoutApi::class)

package dev.aarso.mail.app.ui.accounts

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import dev.aarso.mail.app.platform.ConsentNeeded
import dev.aarso.mail.app.platform.ConsentRequiredException
import dev.aarso.mail.app.platform.Work
import dev.aarso.mail.app.ui.LocalApp
import dev.aarso.mail.app.ui.LocalBridge
import dev.aarso.mail.app.ui.components.CenteredLabel
import dev.aarso.mail.app.ui.components.LineField
import dev.aarso.mail.app.ui.components.PageFooter
import dev.aarso.mail.app.ui.components.ProviderStrip
import dev.aarso.mail.app.ui.components.formGutter
import dev.aarso.mail.app.ui.components.Page
import dev.aarso.mail.app.ui.components.ProvenanceMark
import dev.aarso.mail.app.ui.components.SectionLabel
import dev.aarso.mail.app.ui.components.SheetChip
import dev.aarso.mail.app.ui.components.SolidButton
import dev.aarso.mail.app.ui.components.TextAction
import dev.aarso.mail.app.ui.theme.Palette
import dev.aarso.mail.app.ui.theme.Type
import dev.aarso.mail.discovery.DiscoveredConfig
import dev.aarso.mail.discovery.DiscoverySource
import dev.aarso.mail.discovery.Providers
import dev.aarso.mail.discovery.ServerTemplate
import dev.aarso.mail.discovery.SignIn
import androidx.compose.runtime.LaunchedEffect
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.Identity
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import dev.aarso.mail.net.AuthenticationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/**
 * Adding an account, for any provider: type the address and the right servers are found (built-in
 * presets, the provider's own autoconfig, Thunderbird's database, DNS SRV and MX); then the sign-in
 * that provider actually supports — Google's or Microsoft's own consent screen, an app password
 * with the exact steps to make one (iCloud, Yahoo, AOL…), a Fastmail API token, or a password —
 * and every server setting stays editable for anything unusual (a company server, Proton Bridge).
 */
@Composable
fun AccountSetupScreen(reauthAccountId: Long?, onDone: () -> Unit) {
    val app = LocalApp.current
    val g = app.graph
    val bridge = LocalBridge.current
    val scope = rememberCoroutineScope()

    var email by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf("") }
    var name by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf("") }
    var configs by remember { mutableStateOf<List<DiscoveredConfig>>(emptyList()) }
    var chosen by remember { mutableStateOf<DiscoveredConfig?>(null) }
    var secret by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var manual by remember { mutableStateOf(false) }
    var provider by remember { mutableStateOf<dev.aarso.mail.discovery.ProviderPreset?>(null) }
    var auth by remember { mutableStateOf(AuthKind.PASSWORD) }

    // Manual / editable server settings.
    var protocol by remember { mutableStateOf(IncomingProtocol.IMAP) }
    var inHost by remember { mutableStateOf("") }
    var inPort by remember { mutableStateOf("993") }
    var inSec by remember { mutableStateOf(Security.SSL_TLS) }
    var outHost by remember { mutableStateOf("") }
    var outPort by remember { mutableStateOf("587") }
    var outSec by remember { mutableStateOf(Security.STARTTLS) }
    var user by remember { mutableStateOf("") }
    var jmapUrl by remember { mutableStateOf("") }

    fun choose(c: DiscoveredConfig) {
        chosen = c
        protocol = c.protocol
        c.incoming?.let { inHost = it.host; inPort = it.port.toString(); inSec = it.security }
        c.smtp?.let { outHost = it.host; outPort = it.port.toString(); outSec = it.security }
        user = c.username
        jmapUrl = c.jmapSessionUrl.orEmpty()
        auth = SignIn.plan(c, g.tokens.registered).options.firstOrNull() ?: AuthKind.PASSWORD
    }

    var existing by remember { mutableStateOf<Account?>(null) }
    LaunchedEffect(reauthAccountId) {
        val a = reauthAccountId?.let { g.store.account(it) } ?: return@LaunchedEffect
        existing = a
        email = a.email; name = a.displayName
        val preset = Providers.byId(a.providerId)
        val c = DiscoveredConfig(
            source = DiscoverySource.PRESET, preset = preset, protocol = a.protocol,
            incoming = a.incoming?.let { ServerTemplate(it.host, it.port, it.security) },
            smtp = a.outgoing?.let { ServerTemplate(it.host, it.port, it.security) },
            jmapSessionUrl = a.jmapSessionUrl, username = a.incoming?.username ?: a.email,
            auth = preset?.auth ?: listOf(a.auth), oauthProvider = a.oauthProvider ?: preset?.oauthProvider,
        )
        configs = listOf(c)
        choose(c)
        if (a.auth in SignIn.plan(c, g.tokens.registered).options) auth = a.auth
    }

    fun buildAccount(): Account {
        val preset = chosen?.preset
        val ref = existing?.secret ?: SecretRef("acct." + UUID.randomUUID())
        // A provider's app password (Fastmail) is for IMAP; a JMAP server typed in by hand is JMAP however it signs in.
        val useJmap = protocol == IncomingProtocol.JMAP && (preset == null || auth != AuthKind.APP_PASSWORD)
        val proto = if (protocol == IncomingProtocol.JMAP && !useJmap) IncomingProtocol.IMAP else protocol
        val base = existing
        return (base ?: Account(email = email.trim(), displayName = "", providerId = "custom", protocol = IncomingProtocol.IMAP, auth = auth, secret = ref)).copy(
            email = email.trim(),
            displayName = name.trim().ifBlank { email.substringBefore('@') },
            providerId = preset?.id ?: "custom",
            protocol = proto,
            incoming = if (proto == IncomingProtocol.JMAP) null else ServerEndpoint(inHost.trim(), inPort.toIntOrNull() ?: 993, inSec, user.trim().ifBlank { email.trim() }),
            outgoing = if (proto == IncomingProtocol.JMAP || outHost.isBlank()) null else ServerEndpoint(outHost.trim(), outPort.toIntOrNull() ?: 587, outSec, user.trim().ifBlank { email.trim() }),
            jmapSessionUrl = jmapUrl.trim().ifBlank { null },
            auth = auth,
            oauthProvider = if (auth == AuthKind.OAUTH2) chosen?.oauthProvider else null,
            secret = ref,
            identities = base?.identities?.takeIf { it.isNotEmpty() } ?: listOf(Identity(EmailAddress(email.trim(), name.trim().ifBlank { null }), isDefault = true)),
        )
    }

    /** [replaced] is the secret this sign-in overwrote (signing in again), put back if the new one is refused. */
    suspend fun finish(account: Account, replaced: String? = null) {
        busy = "Checking"
        error = null
        try {
            g.connector.verify(account)
            val first = g.accountsNow().isEmpty()
            val saved = g.store.saveAccount(account)
            g.updateSettings { it.copy(onboarded = true) }
            if (first) bridge.requestNotifications()
            busy = FETCHING
            g.scope.launch { g.sync.sync(saved, inboxOnly = true); g.sync.sync(saved) }
            Work.syncNow(g.context, saved.id)
            onDone()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: ConsentRequiredException) {
            error = "Google still needs your permission. Tap Sign in and allow access."
        } catch (e: Exception) {
            error = SignIn.explain(e, chosen?.preset, auth)
        } finally {
            if (busy != FETCHING) {
                busy = null
                // A sign-in that didn't work leaves nothing sealed behind, and never costs an account the password that worked.
                withContext(NonCancellable) {
                    runCatching { if (existing == null) g.secrets.delete(account.secret) else if (replaced != null) g.secrets.put(account.secret, replaced) }
                }
            }
        }
    }

    fun signIn() = scope.launch {
        val account = buildAccount()
        if (existing == null && g.accountsNow().any { it.email.equals(account.email, true) && it.incoming?.host == account.incoming?.host }) {
            error = "${account.email} is already here. To change its password, open it in Settings and tap Sign in again."
            return@launch
        }
        error = null
        try {
            when {
                auth == AuthKind.OAUTH2 && account.oauthProvider == "google" -> {
                    busy = "Waiting for Google"
                    try {
                        g.tokens.accessToken(account)
                    } catch (e: ConsentRequiredException) {
                        val c = e.consent as ConsentNeeded.Google
                        val result = bridge.startIntentSender(c.pendingIntent)
                        if (g.tokens.completeGoogleConsent(account.email, result.data) == null) { error = "Google sign-in was cancelled"; return@launch }
                    }
                    finish(account)
                }
                auth == AuthKind.OAUTH2 && account.oauthProvider == "microsoft" -> {
                    busy = "Waiting for Microsoft"
                    val before = g.secrets.get(account.secret)
                    val data = bridge.startForResult(g.tokens.microsoftSignInIntent(bridge.activity, account.email)).data
                    if (data == null) { error = "Microsoft sign-in was cancelled"; return@launch }
                    g.tokens.completeMicrosoft(data, account.secret)
                    finish(account, replaced = before)
                }
                else -> {
                    val before = g.secrets.get(account.secret)
                    g.secrets.put(account.secret, SignIn.cleanSecret(secret, auth))
                    finish(account, replaced = before)
                }
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: android.content.ActivityNotFoundException) {
            error = "This sign-in opens in a web browser, and this phone has none turned on."
        } catch (e: Exception) {
            // Anything before the server was asked: a refused consent, a Keystore that would not seal the secret.
            error = if (e is AuthenticationException) e.message else SignIn.explain(e, chosen?.preset, auth)
        } finally {
            if (busy != FETCHING) busy = null
        }
    }

    val step1 = chosen == null && !manual
    // The address as typed, or a bare name plus the provider circle that was tapped.
    val address = when {
        email.contains('@') -> email.trim()
        provider != null && email.isNotBlank() -> email.trim() + "@" + (provider!!.domains.firstOrNull() ?: "")
        else -> email.trim()
    }

    /** Back to a blank form: one provider's servers must not turn up in the settings for the next address. */
    fun clearServers() {
        chosen = null; configs = emptyList(); auth = AuthKind.PASSWORD; secret = ""; error = null
        protocol = IncomingProtocol.IMAP; user = ""; jmapUrl = ""
        inHost = ""; inPort = "993"; inSec = Security.SSL_TLS
        outHost = ""; outPort = "587"; outSec = Security.STARTTLS
    }

    fun backOneStep() {
        when {
            reauthAccountId != null -> onDone()
            chosen != null || manual -> { clearServers(); manual = false }
            else -> onDone()
        }
    }
    androidx.activity.compose.BackHandler(enabled = !step1) { backOneStep() }

    fun lookUp() {
        if (!address.contains('@') || busy != null) return
        scope.launch {
            email = address
            busy = "Looking up ${address.substringAfter('@')}"
            configs = runCatching { g.discovery.confirmGuesses(g.discovery.discover(address)) }.getOrDefault(emptyList())
            busy = null
            val first = configs.firstOrNull()
            when {
                first != null -> choose(first)
                !online(g.context) -> error = "This phone is offline. Connect, then tap Continue again."
                else -> { manual = true; error = "Couldn't find mail servers for ${address.substringAfter('@')}. Check the address, or enter the servers below." }
            }
        }
    }

    val plan = chosen?.let { SignIn.plan(it, g.tokens.registered) }
    val blocked = plan?.unavailable != null
    val ready = !blocked && busy == null && email.contains('@') && (auth == AuthKind.OAUTH2 || secret.isNotBlank()) &&
        (protocol == IncomingProtocol.JMAP && jmapUrl.isNotBlank() || inHost.isNotBlank())

    Page(
        title = when {
            reauthAccountId != null -> "Sign in again"
            step1 -> "Add an account"
            else -> chosen?.preset?.name ?: "Server settings"
        },
        onBack = { backOneStep() },
        subtitle = if (step1) null else email.takeIf { it.isNotBlank() },
        footer = {
            PageFooter(
                primary = busy ?: when {
                    step1 -> "Continue"
                    blocked -> "Go back"
                    auth == AuthKind.OAUTH2 -> "Sign in with ${chosen?.preset?.name ?: "provider"}"
                    else -> "Sign in"
                },
                onPrimary = { if (step1) lookUp() else if (blocked) backOneStep() else if (busy == null) signIn() },
                secondary = when {
                    step1 || blocked -> "Enter servers myself"
                    manual -> if (chosen != null) "Hide server settings" else "Back"
                    else -> "Server settings"
                },
                onSecondary = {
                    when {
                        step1 -> { clearServers(); manual = true }
                        blocked -> { clearServers(); manual = true }
                        manual -> if (chosen != null) manual = false else backOneStep()
                        else -> manual = true
                    }
                },
                enabled = if (step1) (address.contains('@') && busy == null) else blocked || ready,
            )
        },
    ) {
        val gutter = formGutter()
        val scroll = rememberScrollState()
        // What went wrong is written under the form; with the server settings open that is below the fold.
        LaunchedEffect(error) { if (error != null) { kotlinx.coroutines.delay(50); scroll.animateScrollTo(scroll.maxValue) } }
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            Spacer(Modifier.height(28.dp))
            if (step1) {
                Column(Modifier.padding(horizontal = gutter)) {
                    LineField(
                        email, { email = it; error = null },
                        provider?.let { "you@${it.domains.firstOrNull() ?: "example.com"}" } ?: "you@example.com",
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                    )
                    Spacer(Modifier.height(14.dp))
                    LineField(name, { name = it }, "Your name, as people see it")
                }
                Spacer(Modifier.height(30.dp))
                CenteredLabel("Works with")
                ProviderStrip(
                    providers = remember { SignIn.offered(g.tokens.registered) },
                    selectedId = provider?.id,
                    onPick = { p -> provider = if (provider?.id == p.id) null else p },
                )
                Text(
                    "…and any provider with IMAP, POP3 or JMAP; Zoho, GMX, Posteo, mailbox.org, Yandex, your company’s server.",
                    style = Type.small.copy(color = Palette.SheetInkDim, textAlign = androidx.compose.ui.text.style.TextAlign.Center),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = gutter + 8.dp, vertical = 26.dp),
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) { TextAction("Privacy policy", Palette.Navy, { app.open(dev.aarso.mail.app.ui.Screen.Privacy) }) }
                busy?.let { Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) { ProvenanceMark(true, working = true) } }
            } else Column(Modifier.padding(horizontal = gutter)) {
                val preset = chosen?.preset
                chosen?.source?.let { s -> if (s != DiscoverySource.PRESET) Text("Settings found via ${s.name.lowercase().replace('_', ' ')}", style = Type.small.copy(color = Palette.SheetInkDim)) }

                if (plan?.unavailable != null) {
                    Text(plan.unavailable!!, style = Type.body.copy(color = Palette.Danger), modifier = Modifier.padding(top = 16.dp))
                } else if (plan != null) {
                    val options = plan.options
                    if (options.size > 1) {
                        CenteredLabel("Sign in with")
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                            for (o in options) SheetChip(
                                when (o) { AuthKind.OAUTH2 -> "${preset?.name ?: "Provider"} account"; AuthKind.APP_PASSWORD -> "App password"; AuthKind.API_TOKEN -> "API token"; AuthKind.PASSWORD -> "Password" },
                                auth == o, { auth = o },
                            )
                        }
                    }
                    // What to do on the provider's side first (turn IMAP on, make an app password), whatever the sign-in is.
                    for ((i, st) in SignIn.steps(preset, auth).withIndex()) Row(Modifier.padding(top = 12.dp)) {
                        Text("${i + 1}", style = Type.small.copy(color = Palette.Navy, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold), modifier = Modifier.width(22.dp))
                        Text(st, style = Type.small)
                    }
                    if (auth != AuthKind.OAUTH2) {
                        if (auth == AuthKind.APP_PASSWORD || auth == AuthKind.API_TOKEN) preset?.appPasswordUrl?.let { url ->
                            TextAction(if (auth == AuthKind.API_TOKEN) "Create a token" else "Create an app password", Palette.SheetLink, { bridge.launch(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) })
                        }
                        Spacer(Modifier.height(10.dp))
                        LineField(secret, { secret = it; error = null }, when (auth) { AuthKind.APP_PASSWORD -> "App password"; AuthKind.API_TOKEN -> "API token"; else -> "Password" },
                            visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    }
                }

                if (manual) {
                    if (chosen == null) {
                        LineField(email, { email = it }, "you@example.com", keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
                        LineField(name, { name = it }, "Your name")
                        LineField(secret, { secret = it; error = null }, "Password", visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    }
                    CenteredLabel("Incoming")
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), modifier = Modifier.fillMaxWidth()) {
                        for (p in IncomingProtocol.entries) SheetChip(p.name, protocol == p, {
                            protocol = p
                            if (p == IncomingProtocol.POP3 && inPort == "993") inPort = "995"
                            if (p == IncomingProtocol.IMAP && inPort == "995") inPort = "993"
                        })
                    }
                    if (protocol == IncomingProtocol.JMAP) {
                        LineField(jmapUrl, { jmapUrl = it }, "https://jmap.example.com/.well-known/jmap")
                    } else {
                        LineField(inHost, { inHost = it }, "imap.example.com")
                        Row { LineField(inPort, { inPort = it.filter(Char::isDigit) }, "Port", Modifier.width(90.dp)); Spacer(Modifier.width(12.dp)); SecurityChips(inSec) { inSec = it } }
                        LineField(user, { user = it }, "Username (usually your address)")
                    }
                    CenteredLabel("Sending (SMTP)")
                    LineField(outHost, { outHost = it }, if (protocol == IncomingProtocol.JMAP) "Not needed for JMAP" else "smtp.example.com")
                    if (protocol != IncomingProtocol.JMAP && outHost.isBlank()) Text("Without a sending server this account can only read mail.", style = Type.small.copy(color = Palette.SheetInkDim))
                    Row { LineField(outPort, { outPort = it.filter(Char::isDigit) }, "Port", Modifier.width(90.dp)); Spacer(Modifier.width(12.dp)); SecurityChips(outSec) { outSec = it } }
                    if (inSec == Security.NONE || outSec == Security.NONE) Text("Without encryption your password can be read on the way, so this works only with a server on your own network.", style = Type.small.copy(color = Palette.Danger), modifier = Modifier.padding(top = 6.dp))
                }
                if (configs.size > 1) {
                    CenteredLabel("Other settings found")
                    for (c in configs.filter { it != chosen }.take(3)) TextAction("${c.displayName} · ${c.protocol}", Palette.SheetLink, { choose(c) })
                }
                busy?.let { Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.Center) { ProvenanceMark(true, working = true) } }
            }
            error?.let { Text(it, style = Type.small.copy(color = Palette.Danger), modifier = Modifier.padding(horizontal = gutter, vertical = 8.dp)) }
            Spacer(Modifier.height(24.dp))
        }
    }
}

private const val FETCHING = "Fetching your mail"

private fun online(context: android.content.Context): Boolean {
    val cm = context.getSystemService(android.net.ConnectivityManager::class.java) ?: return true
    return cm.getNetworkCapabilities(cm.activeNetwork)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
}

@Composable
private fun SecurityChips(value: Security, onChange: (Security) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 4.dp)) {
        for (s in Security.entries) SheetChip(when (s) { Security.SSL_TLS -> "TLS"; Security.STARTTLS -> "STARTTLS"; Security.NONE -> "None" }, value == s, { onChange(s) })
    }
}
