package dev.aarso.mail.app

import androidx.compose.ui.test.performScrollTo
import org.junit.Assert.assertFalse
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.assertCountEquals
import dev.aarso.mail.app.ui.home.AssistantContent
import org.junit.Assert.assertEquals
import kotlinx.coroutines.flow.first
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.test.onNodeWithContentDescription
import org.junit.Assert.assertTrue
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.platform.testTag
import dev.aarso.mail.app.ui.compose.AttachMailContent
import android.app.Application
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResult
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.longClick
import androidx.test.core.app.ApplicationProvider
import com.github.takahirom.roborazzi.captureRoboImage
import dev.aarso.mail.app.ui.ActivityBridge
import dev.aarso.mail.app.ui.AppRoot
import dev.aarso.mail.app.ui.AppState
import dev.aarso.mail.app.ui.LocalApp
import dev.aarso.mail.app.ui.LocalBridge
import dev.aarso.mail.app.ui.Screen
import dev.aarso.mail.app.ui.compose.ComposeScreen
import dev.aarso.mail.app.ui.compose.WriteRoom
import dev.aarso.mail.app.ui.find.FindRoom
import dev.aarso.mail.app.ui.list.MailboxScreen
import dev.aarso.mail.app.ui.places.PlacesRoom
import dev.aarso.mail.app.ui.reader.ReaderScreen
import dev.aarso.mail.app.ui.rules.RulesRoom
import dev.aarso.mail.app.ui.settings.SettingsScreen
import dev.aarso.mail.app.ui.theme.MailTheme
import dev.aarso.mail.app.ui.theme.Palette
import dev.aarso.mail.app.ui.theme.ThemeFile
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.AuthKind
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.ClassificationSource
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.Flags
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.MailRule
import dev.aarso.mail.model.Mailbox
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.model.MessageBody
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.model.RuleAction
import dev.aarso.mail.model.SecretRef
import dev.aarso.mail.model.Security
import dev.aarso.mail.model.ServerEndpoint
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * Renders the real screens, on a real store, on the JVM — the check that the home screen still
 * reads like its reference design, and that nothing throws while composing. Images land in
 * app/build/screens/ for review.
 */
@OptIn(androidx.compose.ui.test.ExperimentalTestApi::class)
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h891dp-xxhdpi", application = Application::class)
class ScreensTest {

    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private lateinit var graph: AppGraph
    private lateinit var state: AppState
    private var firstId = 0L

    private val lines = listOf(
        Triple("Fin, Anthropic's chatbot", Category.REPLIES, "Fin, Anthropic's chatbot, says your refund for the duplicate charge is approved and arrives in 5–10 days."),
        Triple("Priya Raman", Category.REPLIES, "Priya agrees to Thursday at 3 and asks you to bring the signed lease."),
        Triple("Marcus Lee", Category.REPLIES, "Marcus sent the revised deck and needs your comments by Friday noon."),
        Triple("GitHub", Category.TICKETS, "GitHub: 2 reviewers approved your pull request #482; one check is still failing."),
        Triple("Linear", Category.TICKETS, "Linear: ENG-1931 was assigned to you, due Monday."),
        Triple("Zendesk", Category.TICKETS, "Support replied to ticket 88213 asking for your order number."),
        Triple("Apple", Category.OTP, "Apple sent your sign-in code 482 913; it expires in 10 minutes."),
        Triple("Lufthansa", Category.TRAVEL, "Lufthansa: check-in is open for LH 401 to Frankfurt tomorrow at 18:40, seat 23A."),
        Triple("Airbnb", Category.TRAVEL, "Airbnb confirms 3 nights in Lisbon from 14 Nov; check-in after 15:00."),
        Triple("Amazon", Category.SHIPPING, "Amazon says your headphones arrive today between 14:00 and 18:00."),
        Triple("Monzo", Category.FINANCE, "Monzo: your card was charged £42.10 at Waitrose."),
        Triple("Stratechery", Category.NEWSLETTERS, "Ben Thompson on why aggregators win the AI distribution fight."),
    )

    @org.junit.After
    fun closeStore() {
        // This test's background work ends with it; left running, its errors land in whichever test comes next.
        graph.scope.cancel()
        runCatching { graph.store.close() }
        Palette.wear(null)
    }

    @Before
    fun seed() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        // The database is three files in WAL mode. Deleting only the main one left the last test's -wal and -shm to be replayed
        // onto the next test's brand-new database — the likely reason a seeded rule sometimes never showed up.
        for (suffix in listOf("", "-wal", "-shm", "-journal")) File(app.getDatabasePath("mail.db").path + suffix).delete()
        // The provider strip drifts on its own; frozen here so captures stay still (the drift has its own test).
        android.provider.Settings.Global.putFloat(app.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 0f)
        androidx.work.testing.WorkManagerTestInitHelper.initializeTestWorkManager(app)
        graph = AppGraph(app)
        runBlocking {
            val acct = graph.store.saveAccount(
                Account(
                    email = "mi@gmail.com", displayName = "Mi", providerId = "gmail", protocol = IncomingProtocol.IMAP,
                    incoming = ServerEndpoint("imap.gmail.com", 993, Security.SSL_TLS, "mi@gmail.com"),
                    outgoing = ServerEndpoint("smtp.gmail.com", 465, Security.SSL_TLS, "mi@gmail.com"),
                    auth = AuthKind.APP_PASSWORD, secret = SecretRef("test"),
                ),
            )
            val boxes = graph.store.upsertMailboxes(
                acct.id,
                listOf(
                    Mailbox(accountId = acct.id, remoteId = "INBOX", name = "Inbox", role = MailboxRole.INBOX),
                    Mailbox(accountId = acct.id, remoteId = "Sent", name = "Sent", role = MailboxRole.SENT),
                    Mailbox(accountId = acct.id, remoteId = "Archive", name = "Archive", role = MailboxRole.ARCHIVE),
                    Mailbox(accountId = acct.id, remoteId = "Trash", name = "Trash", role = MailboxRole.TRASH),
                    Mailbox(accountId = acct.id, remoteId = "Receipts", name = "Receipts"),
                ),
                removeOthers = false,
            )
            val inbox = boxes.first { it.role == MailboxRole.INBOX }
            val now = System.currentTimeMillis()
            val headers = (0 until 60).map { i ->
                val (who, cat, tldr) = lines[i % lines.size]
                MessageHeader(
                    accountId = acct.id, mailboxId = inbox.id, uid = 1000L + i, messageId = "<m$i@test>", threadKey = "t$i",
                    subject = tldr.substringAfter(": ").take(48), from = EmailAddress("${who.lowercase().replace(Regex("[^a-z]"), "")}@example.com", who),
                    to = listOf(EmailAddress("mi@gmail.com", "Mi")), sentAt = now - i * 17 * 60_000L, receivedAt = now - i * 17 * 60_000L,
                    flags = if (i % 3 == 0) Flags.SEEN else 0, preview = tldr, category = cat, categorySource = ClassificationSource.HEURISTIC,
                    tldr = tldr, tldrSource = if (i % 2 == 0) ClassificationSource.ON_DEVICE_MODEL else ClassificationSource.HEURISTIC,
                    otpCode = if (cat == Category.OTP) "482913" else null, size = 24_000L + i * 1000, attachmentCount = if (i % 5 == 0) 1 else 0,
                )
            }
            val stored = graph.store.insertMessages(headers)
            for (h in stored) graph.store.updateDerived(h.id, category = h.category, tldr = h.tldr, tldrSource = h.tldrSource, otp = h.otpCode)
            firstId = stored.first().id
            graph.store.saveBody(MessageBody(firstId, text = "Hi Mi,\n\nGood news — the duplicate charge from 2 November has been refunded. It can take 5–10 working days to appear on your statement.\n\nIs there anything else I can help with?\n\nFin\nAnthropic support\n\n> On Mon, Mi wrote:\n> I was charged twice this month.", fetchedAt = now), stored.first())
            graph.store.recordContacts(listOf(EmailAddress("priya@example.com", "Priya Raman"), EmailAddress("marcus@example.com", "Marcus Lee")), sentByMe = true, at = now)
            graph.store.saveRule(MailRule(name = "Old newsletters", query = "category:newsletters older_than:7d in:inbox", actions = listOf(RuleAction.Archive)))
            graph.search.refreshAccounts()
        }
        state = AppState(graph, graph.scope)
    }

    private fun show(name: String, waitFor: String? = null, content: @Composable () -> Unit) {
        val bridge = object : ActivityBridge {
            override val activity get() = rule.activity
            override suspend fun startForResult(intent: Intent) = ActivityResult(0, null)
            override suspend fun startIntentSender(pending: PendingIntent) = ActivityResult(0, null)
            override suspend fun pickDocuments(types: Array<String>, multiple: Boolean) = emptyList<Uri>()
            override suspend fun createDocument(name: String, mime: String): Uri? = null
            override fun launch(intent: Intent) {}
            override fun requestNotifications() {}
            override suspend fun requestPermission(permission: String) = false
        }
        rule.setContent {
            MailTheme { CompositionLocalProvider(LocalApp provides state, LocalBridge provides bridge) { content() } }
        }
        if (waitFor != null) rule.waitUntil(30_000) { rule.onAllNodesWithText(waitFor, substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/screens/$name.png")
    }

    @Test fun home() = show("home", waitFor = "REPLIES") { AppRoot(state) }

    @Test fun homeSubjects() {
        graph.updateSettings { it.copy(tldr = false) }
        show("home-subjects", waitFor = "REPLIES") { AppRoot(state) }
    }

    @Test fun homeLongPhrase() {
        graph.updateSettings { it.copy(digestWindow = dev.aarso.mail.digest.DigestWindow.SINCE_LAST_LOOK) }
        show("home-long-phrase", waitFor = "REPLIES") { AppRoot(state) }
    }

    @Test fun selecting() {
        show("mailbox", waitFor = "messages") { MailboxScreen(Screen.Mailbox("Inbox", "in:inbox")) {} }
        rule.onAllNodesWithText("Priya agrees", substring = true)[0].performTouchInput { longClick() }
        rule.waitUntil(5_000) { rule.onAllNodesWithText("selected", substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.onAllNodesWithText("Marcus sent", substring = true)[0].performClick()
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/screens/mailbox-selecting.png")
    }

    @Test fun providerStripDriftsAndIsDraggable() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        android.provider.Settings.Global.putFloat(app.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        val providers = dev.aarso.mail.discovery.Providers.featured
        rule.mainClock.autoAdvance = false
        rule.setContent {
            MailTheme { androidx.compose.foundation.layout.Box(Modifier.testTag("strip")) { dev.aarso.mail.app.ui.components.ProviderStrip(providers, null, {}) } }
        }
        fun x() = rule.onNodeWithContentDescription("Gmail").fetchSemanticsNode().positionInRoot.x
        rule.mainClock.advanceTimeBy(200)
        val a = x()
        rule.mainClock.advanceTimeBy(3_000)
        val b = x()
        assertTrue("the strip drifts by itself ($a -> $b)", b < a - 20f)
        rule.onNodeWithTag("strip").performTouchInput { swipeLeft() }
        rule.mainClock.advanceTimeBy(400)
        val c = x()
        assertTrue("a swipe moves it ($b -> $c)", kotlin.math.abs(c - b) > 100f)
    }

    @Test fun firstRun() = show("first-run", waitFor = "set up yet") { dev.aarso.mail.app.ui.components.FirstRun {} }

    @Test fun setup() = show("setup", waitFor = "WORKS WITH") { dev.aarso.mail.app.ui.accounts.AccountSetupScreen(null) {} }

    @Test fun setupStepTwo() {
        val id = runBlocking { graph.store.accounts().first().id }
        show("setup-sign-in", waitFor = "Sign in") { dev.aarso.mail.app.ui.accounts.AccountSetupScreen(id) {} }
    }

    @Test fun brandSplash() = show("brand-splash") { dev.aarso.mail.app.ui.components.BrandSplash() }

    @Test fun brandIcon() = show("brand-icon") {
        Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
            Box(Modifier.size(240.dp).clip(RoundedCornerShape(56.dp)).background(Color(0xFF1F3354))) {
                Image(painterResource(dev.aarso.mail.app.R.drawable.ic_launcher_foreground), null, Modifier.fillMaxSize())
            }
        }
    }

    @Test fun ruleEditor() = show("rule-editor", waitFor = "Save") {
        dev.aarso.mail.app.ui.rules.RuleEditor(MailRule(name = "Old newsletters", query = "category:newsletters older_than:7d in:inbox", actions = listOf(RuleAction.Archive))) {}
    }

    @Test fun emptyFolder() = show("mailbox-empty", waitFor = "is empty") { MailboxScreen(Screen.Mailbox("Trash", "in:trash")) {} }

    @Test fun outbox() = show("outbox-empty", waitFor = "waiting to send") { dev.aarso.mail.app.ui.compose.OutboxScreen {} }

    @Test fun attachSheet() = show("attach-sheet", waitFor = "Attach mail") {
        Column(Modifier.fillMaxSize().background(Color.White).padding(horizontal = 24.dp, vertical = 32.dp)) {
            AttachMailContent { _, _, _ -> }
        }
    }

    @Test fun findTypeahead() {
        show("find-typeahead", waitFor = "TRY") { FindRoom {} }
        rule.onNode(androidx.compose.ui.test.hasSetTextAction()).performTextInput("from:pri")
        rule.waitUntil(8_000) { rule.onAllNodesWithText("Priya", substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/screens/find-typeahead.png")
    }

    @Test fun findResults() {
        show("find-results", waitFor = "TRY") { FindRoom {} }
        rule.onNode(androidx.compose.ui.test.hasSetTextAction()).performTextInput("refund")
        rule.waitUntil(8_000) { rule.onAllNodesWithText("Refine", substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/screens/find-results.png")
    }

    @Test fun places() = show("room-places", waitFor = "Inbox") { PlacesRoom({}, {}) }

    @Test fun find() = show("room-find", waitFor = "TRY") { FindRoom {} }

    @Test fun rules() {
        assertTrue("the seeded rule is in the store", runBlocking { graph.store.rules() }.any { it.name == "Old newsletters" })
        show("room-rules", waitFor = "Old newsletters") { RulesRoom {} }
    }

    @Test fun write() = show("room-write", waitFor = "New message") { WriteRoom {} }

    @Test fun mailbox() = show("mailbox", waitFor = "messages") { MailboxScreen(Screen.Mailbox("Inbox", "in:inbox")) {} }

    /** A conversation of four messages, so the reader has cards to stack. */
    private fun conversation(): Long = runBlocking {
        val first = graph.store.header(firstId)!!
        val now = System.currentTimeMillis()
        val extra = listOf("Priya Raman" to "Thanks Fin — can you confirm the amount?", "Fin" to "Confirmed: the full charge is refunded.", "Priya Raman" to "Great, that settles it.").mapIndexed { i, (who, text) ->
            first.copy(
                id = 0, uid = 5000L + i, messageId = "<c$i@test>", threadKey = first.threadKey, subject = first.subject,
                from = EmailAddress("${who.lowercase().replace(" ", "")}@example.com", who), receivedAt = now - (3 - i) * 60_000L, sentAt = now - (3 - i) * 60_000L,
                preview = text, tldr = text,
            )
        }
        graph.store.insertMessages(extra).forEach { graph.store.saveBody(MessageBody(it.id, text = it.preview + "\n\n> On Mon, Fin wrote:\n> earlier words"), it) }
        firstId
    }

    @Test fun readerCarouselAndCards() {
        val id = conversation()
        val ids = runBlocking { graph.store.observeMessages { graph.store.threadMessages(graph.store.header(id)!!.threadKey, graph.store.header(id)!!.accountId) }.first() }.map { it.id }
        show("reader-carousel", waitFor = "refund") { ReaderScreen(id, listOf(id) + ids.filter { it != id }.take(1) + listOf(id + 1)) {} }
    }

    @Test fun tabsOpenAndCloseLikeTabs() {
        val a = runBlocking { graph.store.accounts().first() }
        val s = state
        assertEquals(1, s.tabs.size)
        s.open(Screen.Reader(firstId)); s.open(Screen.Reader(firstId + 1))
        assertEquals("two conversations, two tabs", 3, s.tabs.size)
        s.open(Screen.Reader(firstId))
        assertEquals("opening one again switches to it", 3, s.tabs.size)
        s.compose(Drafts.new(a))
        assertEquals(4, s.tabs.size)
        s.open(Screen.Settings)
        assertTrue("navigation goes to Home", s.active === s.home && s.home.stack.last() == Screen.Settings)
        s.activate(s.tabs.last())
        assertTrue(s.back())
        assertEquals("back from a tab's only page closes the tab", 3, s.tabs.size)
        assertTrue("and lands on a tab that is still open", s.active in s.tabs)
    }

    @Test fun tabBarRender() {
        s0()
        show("tabs", waitFor = "Outbox") {
            AppRoot(state)
        }
    }

    private fun s0() {
        state.open(Screen.Reader(firstId)); state.open(Screen.Outbox)
    }

    private fun sampleRun(vararg ids: Long) = dev.aarso.mail.ai.AgentRun(
        listOf(
            dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.ARCHIVE, "Archive ${ids.size} newsletters", "You haven't opened the last six.", ids.toList()),
            dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.DRAFT_REPLY, "Reply to Priya Raman", "She asks if Thursday at 3 works.", listOf(ids.first()), "Thursday at 3 works for me — I'll bring the signed lease."),
            dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.SNOOZE, "Snooze the deck from Marcus", "Comments are due Friday noon.", listOf(ids.last()), "2026-11-25T09:00"),
            dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.TRASH, "Move 2 expired offers to trash", "Both ended last month.", ids.toList().take(2)),
        ),
        "Two things to tidy, one reply to send and one to put off.", "Gemini Nano on this phone", true, 5,
    )

    @Test fun assistantSheet() {
        val ids = runBlocking { graph.store.headers(listOf(firstId, firstId + 1, firstId + 2)) }.map { it.id }
        graph.assistant.setState(dev.aarso.mail.app.ai.Assistant.State.Done("Tidy up", sampleRun(*ids.toLongArray())))
        show("assistant-sheet", waitFor = "Worked out") {
            Column(Modifier.fillMaxSize().background(Color.White).padding(horizontal = 24.dp, vertical = 32.dp)) {
                AssistantContent("since yesterday") {}
            }
        }
    }

    @Test fun assistantApplyArchivesAndCanBeUndone() {
        val ids = runBlocking { graph.store.headers(listOf(firstId, firstId + 1)) }.map { it.id }
        val before = runBlocking { graph.store.header(ids[0])!!.mailboxId }
        val n = runBlocking {
            graph.assistant.apply(listOf(dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.ARCHIVE, "Archive", ids = ids)), state)
        }
        assertEquals(2, n)
        assertTrue("moved out of the inbox", runBlocking { graph.store.header(ids[0])!!.mailboxId } != before)
        assertTrue("undo is on offer", state.undo.value != null)
        state.undoLast()
        runBlocking { kotlinx.coroutines.delay(500) }
        assertEquals("and undo puts it back", before, runBlocking { graph.store.header(ids[0])!!.mailboxId })
    }

    @Test fun assistantRunning() {
        graph.assistant.setState(dev.aarso.mail.app.ai.Assistant.State.Running("Tidy up", "Gemini Nano on this phone", true,
            listOf("Looked through “category:newsletters older_than:7d” — 14 found", "Read “Sprint review Thursday?”", "Suggests: Archive 14 newsletters"), false))
        show("assistant-running", waitFor = "Working with") {
            Column(Modifier.fillMaxSize().background(Color.White).padding(horizontal = 24.dp, vertical = 32.dp)) {
                AssistantContent("since yesterday") {}
            }
        }
    }

    @Test fun icuBreaksJapaneseIntoWords() {
        val b = dev.aarso.mail.app.search.IcuBoundarySource().boundaries("東京駅で会った", java.util.Locale.ROOT)
        assertTrue("a dictionary-backed breaker splits an unspaced sentence: $b", b.size > 3)
        assertEquals(0, b.first()); assertEquals(7, b.last())
        val idx = dev.aarso.mail.search.IndexText(dev.aarso.mail.app.search.IcuBoundarySource(), "icu")
        val q = idx.forQuery("東京駅")!!
        assertTrue("the query is broken the same way as the index: '$q'", q.contains(" ") || q == "東京駅")
    }

    @Test fun settingsSearchSection() = show("settings-search", waitFor = "Up to date") {
        androidx.compose.foundation.layout.Column(Modifier.fillMaxSize().background(Color.White).padding(24.dp)) { dev.aarso.mail.app.ui.settings.SearchSettings() }
    }

    /** The page closes the moment Send is pressed. What it still has to write must not close with it. */
    @Test fun aMessageOutlivesThePageItWasWrittenOn() {
        val account = runBlocking { graph.store.accounts().first() }
        val draft = runBlocking { graph.store.saveDraft(Drafts.new(account, to = listOf(EmailAddress("priya@example.com", "Priya Raman"))).copy(subject = "Keys", textBody = "Under the mat")) }
        val open = androidx.compose.runtime.mutableStateOf(true)
        show("compose-send", waitFor = "Under the mat") { if (open.value) ComposeScreen(draft) { open.value = false } }
        // Other mail is being written meanwhile, so the page is gone before its turn comes.
        repeat(400) { n -> graph.scope.launch { graph.store.putSetting("busy", "$n") } }
        rule.onNodeWithText("Send").performClick()
        rule.waitUntil(10_000) { !open.value }
        rule.waitForIdle()
        fun waiting() = runBlocking { graph.store.outbox().map { it.draft.subject } }
        rule.waitUntil(20_000) { waiting().isNotEmpty() }
        assertEquals(listOf("Keys"), waiting())
        rule.waitUntil(20_000) { runBlocking { graph.store.drafts().isEmpty() } }
    }

    @Test fun scheduledRulesGetAPeriodicJobThatFollowsThem() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val wm = androidx.work.WorkManager.getInstance(app)
        dev.aarso.mail.app.platform.Work.scheduleRules(app, 60)
        val queued = wm.getWorkInfosForUniqueWork("rules.scheduled").get()
        assertEquals(1, queued.size); assertTrue(queued[0].state == androidx.work.WorkInfo.State.ENQUEUED)
        dev.aarso.mail.app.platform.Work.scheduleRules(app, null)
        assertTrue("no scheduled rules, no job", wm.getWorkInfosForUniqueWork("rules.scheduled").get().all { it.state == androidx.work.WorkInfo.State.CANCELLED })
    }

    private fun addServerAccount() = runBlocking {
        graph.store.saveAccount(dev.aarso.mail.model.Account(email = "me@mailbox.org", displayName = "Me", providerId = "mailboxorg", protocol = IncomingProtocol.IMAP,
            incoming = ServerEndpoint("imap.mailbox.org", 993, Security.SSL_TLS, "me@mailbox.org"), auth = AuthKind.PASSWORD, secret = SecretRef("t2")))
    }

    @Test fun ruleEditorEmpty() {
        show("rule-editor-empty", waitFor = "When mail arrives") { dev.aarso.mail.app.ui.rules.RuleEditor(null) {} }
        rule.onNodeWithText("+ Add condition").assertExists()
        rule.onNodeWithText("+ Add action").assertExists()
        rule.onAllNodesWithText("any of these", substring = true).assertCountEquals(0)      // groups appear only with a second condition
        rule.onNodeWithText("Save").assertExists()
    }

    @Test fun ruleEditorGroup() {
        val r = MailRule(name = "Old Acme mail", query = "", actions = listOf(RuleAction.Archive), condition = dev.aarso.mail.model.Condition.All(listOf(
            dev.aarso.mail.model.Condition.Query("from:@acme.io"), dev.aarso.mail.model.Condition.AgeOver(14 * 24 * 60), dev.aarso.mail.model.Condition.Not(dev.aarso.mail.model.Condition.IsReply))))
        show("rule-editor-group", waitFor = "all of these") { dev.aarso.mail.app.ui.rules.RuleEditor(r) {} }
        rule.onNodeWithText("older than 2 weeks").assertExists()
        rule.onNodeWithText("is a reply").assertExists()
    }

    @Test fun ruleEditorShowsAConflictInOneLine() {
        runBlocking { graph.store.saveRule(MailRule(name = "Receipts", query = "from:@acme.io", actions = listOf(RuleAction.MoveTo(mailbox = "Receipts")))) }
        val r = MailRule(name = "Finance", query = "from:@acme.io", actions = listOf(RuleAction.MoveTo(mailbox = "Finance")))
        show("rule-editor-conflict", waitFor = "different folders") { dev.aarso.mail.app.ui.rules.RuleEditor(r) {} }
        rule.onAllNodesWithText("different folders", substring = true).assertCountEquals(1)
    }

    @Test fun ruleEditorSaysWhyARuleStaysOnThePhone() {
        addServerAccount()
        val r = MailRule(name = "Newsletters", query = "category:newsletters", actions = listOf(RuleAction.Archive))
        show("rule-editor-not-portable", waitFor = "Runs on this phone") { dev.aarso.mail.app.ui.rules.RuleEditor(r) {} }
        rule.waitUntil(10_000) { rule.onAllNodesWithText("decided on this phone", substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithText("Runs on this phone").assertExists()
    }

    @Test fun ruleEditorSaysWhenTheServerCanDoIt() {
        addServerAccount()
        val r = MailRule(name = "Acme", query = "from:@acme.io", actions = listOf(RuleAction.Star))
        show("rule-editor-server", waitFor = "Runs on the server") { dev.aarso.mail.app.ui.rules.RuleEditor(r) {} }
        rule.onNodeWithText("Keep it on this phone").assertExists()
    }

    @Test fun theAssistantsRuleProposalOpensARealRuleInTheEditor() {
        runBlocking {
            graph.assistant.apply(listOf(dev.aarso.mail.ai.ProposedAction(dev.aarso.mail.ai.ActionKind.MAKE_RULE, "Archive Acme mail", query = "from:@acme.io", arg = "archive")), state)
        }
        val open = state.stack.last() as Screen.RuleEditor
        val r = open.rule!!
        assertEquals("from:@acme.io", r.query); assertEquals(listOf<RuleAction>(RuleAction.Archive), r.actions)
        assertEquals(dev.aarso.mail.model.Trigger.OnArrival, r.trigger); assertEquals(dev.aarso.mail.model.Condition.Query("from:@acme.io"), r.effectiveCondition)
        assertEquals(dev.aarso.mail.model.RunLocation.AUTO, r.runLocation); assertFalse(r.confirmed)
        show("rule-editor-from-assistant", waitFor = "Archive Acme mail") { dev.aarso.mail.app.ui.rules.RuleEditor(r) {} }
    }

    @Test fun settingsSwitchesForTheSuggestionsAndTheAssistant() {
        // The store build does not declare photo access, so the screenshot switch is there only in a build that does.
        val app = ApplicationProvider.getApplicationContext<Application>()
        org.robolectric.Shadows.shadowOf(app.packageManager).getInternalMutablePackageInfo(app.packageName).apply {
            requestedPermissions = arrayOf(*(requestedPermissions ?: emptyArray<String>()), android.Manifest.permission.READ_MEDIA_IMAGES)
        }
        show("settings-switches", waitFor = "Offer what I just copied") { dev.aarso.mail.app.ui.settings.SettingsScreen {} }
        assertTrue(graph.settings.value.suggestClipboard); assertTrue(graph.settings.value.assistantAuto); assertFalse(graph.settings.value.suggestScreenshots)
        rule.onNodeWithText("Offer what I just copied").performScrollTo().performClick()
        rule.waitUntil(5_000) { !graph.settings.value.suggestClipboard }
        rule.onNodeWithText("Assistant looks through new mail by itself").performScrollTo().performClick()
        rule.waitUntil(5_000) { !graph.settings.value.assistantAuto }
        // The screenshot switch asks for photo access; the test bridge refuses, so it stays off and says why.
        rule.onNodeWithText("Offer my latest screenshot").performScrollTo().performClick()
        rule.waitForIdle()
        assertFalse(graph.settings.value.suggestScreenshots)
    }

    @Test fun withoutPhotoAccessTheScreenshotOfferIsNotShown() {
        show("settings-no-photos", waitFor = "Offer what I just copied") { dev.aarso.mail.app.ui.settings.SettingsScreen {} }
        rule.onAllNodesWithText("Offer my latest screenshot").assertCountEquals(0)
    }

    private fun setUp(address: String, waitFor: String, name: String) {
        show("$name-address", waitFor = "WORKS WITH") { dev.aarso.mail.app.ui.accounts.AccountSetupScreen(null) {} }
        rule.onAllNodes(androidx.compose.ui.test.hasSetTextAction())[0].performTextInput(address)
        rule.onNodeWithText("Continue").performClick()
        rule.waitUntil(20_000) { rule.onAllNodesWithText(waitFor, substring = true).fetchSemanticsNodes().isNotEmpty() }
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/screens/$name.png")
    }

    // This build is registered with neither Google nor Microsoft, as a build without those ids always is.
    @Test fun gmailAsksForAnAppPasswordAndSaysHowToMakeOne() {
        setUp("ada@gmail.com", "myaccount.google.com/apppasswords", "setup-gmail")
        rule.onNodeWithText("Create an app password").assertExists()
        rule.onAllNodesWithText("Gmail account").assertCountEquals(0)
    }

    @Test fun outlookSaysItCannotBeAddedInsteadOfAskingForAPassword() {
        setUp("ada@outlook.com", "isn't registered with Microsoft yet", "setup-outlook")
        rule.onAllNodes(androidx.compose.ui.test.hasSetTextAction()).assertCountEquals(0)
        rule.onNodeWithText("Go back").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithText("Continue").fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun oneProvidersServersDoNotTurnUpForTheNextAddress() {
        setUp("ada@outlook.com", "isn't registered with Microsoft yet", "setup-again")
        rule.onNodeWithText("Go back").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Enter servers myself").performClick()
        rule.waitForIdle()
        rule.onAllNodesWithText("outlook.office365.com").assertCountEquals(0)
        rule.onNodeWithText("imap.example.com").assertExists() // the placeholder: the field is empty
    }

    @Test fun theServerFormScrollsToItsEnd() {
        show("servers-top", waitFor = "WORKS WITH") { AppRootWithSetup() }
        rule.onNodeWithText("Enter servers myself").performClick()
        rule.waitForIdle()
        rule.onAllNodes(androidx.compose.ui.test.hasSetTextAction())[3].performClick()
        rule.onAllNodesWithText("None")[0].performClick()
        rule.waitForIdle()
        repeat(3) { rule.onRoot().performTouchInput { swipe(androidx.compose.ui.geometry.Offset(width * 0.05f, height * 0.62f), androidx.compose.ui.geometry.Offset(width * 0.05f, height * 0.25f), 300) }; rule.waitForIdle() }
        rule.onRoot().captureRoboImage("build/screens/servers-end.png")
        rule.onNodeWithText("your password can be read on the way", substring = true).assertIsDisplayed()
    }

    @Composable private fun AppRootWithSetup() { androidx.compose.runtime.LaunchedEffect(Unit) { state.open(Screen.AccountSetup()) }; AppRoot(state) }

    @Test fun typingOnAPhysicalKeyboardNeverRunsAShortcut() {
        val a = runBlocking { graph.store.accounts().first() }
        val inbox = runBlocking { graph.store.pendingOpCount() }
        state.compose(Drafts.new(a))
        show("typing", waitFor = "Subject") { AppRoot(state) }
        val body = rule.onNodeWithContentDescription("Subject")
        body.performClick()
        body.performKeyInput {
            for (k in listOf(androidx.compose.ui.input.key.Key.C, androidx.compose.ui.input.key.Key.E, androidx.compose.ui.input.key.Key.G, androidx.compose.ui.input.key.Key.J, androidx.compose.ui.input.key.Key.E)) pressKey(k)
        }
        rule.waitForIdle()
        assertEquals("no second draft was opened", 2, state.tabs.size)
        assertEquals("nothing was archived", inbox, runBlocking { graph.store.pendingOpCount() })
        assertTrue("and every letter arrived", rule.onAllNodesWithText("cegje").fetchSemanticsNodes().isNotEmpty())
    }

    @Test fun protonSaysWhyItNeedsAComputer() = setUp("ada@proton.me", "Proton Mail Bridge", "setup-proton")

    @Test fun aPasswordProviderShowsWhatToTurnOnFirst() = setUp("ada@gmx.net", "POP3/IMAP access", "setup-gmx")

    @Test fun privacyPolicyIsReadableInTheApp() {
        show("privacy", waitFor = "The short version") { dev.aarso.mail.app.ui.settings.PrivacyScreen {} }
        rule.onNodeWithText("the text of your mail is sent to that provider", substring = true).assertExists()
    }

    @Test fun reader() = show("reader", waitFor = "refund") { ReaderScreen(firstId, emptyList()) {} }

    @Test fun compose() {
        val a = runBlocking { graph.store.accounts().first() }
        show("compose", waitFor = "Subject") { ComposeScreen(Drafts.new(a, to = listOf(EmailAddress("priya@example.com", "Priya Raman")))) {} }
    }

    @Test fun settings() = show("settings", waitFor = "ACCOUNTS") { SettingsScreen {} }

    // ---- the same screens in a theme file's colours ----

    /** Pond, as the theme maker at asystemofcells.dev saves it. */
    private val pond = """
        { "version": 1, "name": "Pond", "colors": {
          "light": { "primary": "#2F6B4F", "secondary": "#4F7A8C", "tertiary": "#8A6D1F", "background": "#F5F8F4",
                     "surface": "#FFFFFF", "surfaceVariant": "#E6EDE6", "onBackground": "#16201B", "onSurface": "#16201B" },
          "dark":  { "primary": "#8FD9B0", "secondary": "#8FC1D6", "tertiary": "#E3C36B", "background": "#0A1210",
                     "surface": "#111C18", "surfaceVariant": "#1C2A25", "onBackground": "#E6F2EB", "onSurface": "#E6F2EB" } } }
    """.trimIndent()

    private fun wearPond() = Palette.wear(ThemeFile.parseOrNull(pond))

    @Test fun themedHome() { wearPond(); show("theme-home", waitFor = "REPLIES") { AppRoot(state) } }

    @Test fun themedReader() { wearPond(); show("theme-reader", waitFor = "refund") { ReaderScreen(firstId, emptyList()) {} } }

    @Test fun themedCompose() {
        wearPond()
        val a = runBlocking { graph.store.accounts().first() }
        show("theme-compose", waitFor = "Subject") { ComposeScreen(Drafts.new(a, to = listOf(EmailAddress("priya@example.com", "Priya Raman")))) {} }
    }

    @Test fun themeSettings() {
        graph.updateSettings { it.copy(themeJson = pond) }
        wearPond()
        show("theme-settings", waitFor = "Theme: Pond") {
            Column(Modifier.background(Palette.Sheet).padding(24.dp)) { dev.aarso.mail.app.ui.settings.ThemeSettings() }
        }
        rule.onNodeWithText("Use the app's own").performClick()
        rule.waitForIdle()
        assertEquals("", graph.settings.value.themeJson)
    }

    @Test fun aThemeIsShownBeforeItIsUsed() {
        var used: String? = null
        val picked = dev.aarso.mail.app.ui.settings.PickedTheme.Theme(ThemeFile.parseOrNull(pond)!!, pond)
        show("theme-preview", waitFor = "Pond") {
            Column(Modifier.background(Palette.Sheet).padding(24.dp)) {
                dev.aarso.mail.app.ui.settings.ThemePreview(picked, onUse = { used = it }, onClose = {})
            }
        }
        assertEquals("nothing is used until it is asked for", null, used)
        rule.onNodeWithText("Use it").performClick()
        rule.waitForIdle()
        assertEquals(pond, used)
    }
}
