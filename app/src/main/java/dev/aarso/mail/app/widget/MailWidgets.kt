package dev.aarso.mail.app.widget

import android.content.Context
import com.asystemofcells.widgetkit.Face
import com.asystemofcells.widgetkit.KitWidget
import com.asystemofcells.widgetkit.Snapshot
import com.asystemofcells.widgetkit.WidgetKit
import com.asystemofcells.widgetkit.WidgetSwitch
import dev.aarso.mail.app.AppGraph
import dev.aarso.mail.app.MailApp
import dev.aarso.mail.app.R
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.EmailAddress
import dev.aarso.mail.model.MessageHeader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId

/**
 * The home screen widgets (docs/WIDGETS.md). Each reads the phone's own store when it is drawn, and is drawn again only when
 * that store changes. No timer, no network, no new permission, and nothing a press does can send, delete or move mail.
 */
object MailWidgets {
    private val ALL = arrayOf(
        UnreadWidget::class.java, PeopleWidget::class.java, DayWidget::class.java, SendWidget::class.java,
        StarredWidget::class.java, SnoozedWidget::class.java, QuickWidget::class.java,
    )
    private val TABLES = setOf("account", "mailbox", "message", "outbox", "draft")
    private const val FILE = "checks"

    /** Redraw when what they show changes: at once, then at most every few seconds while a sync is writing. */
    fun follow(g: AppGraph) {
        WidgetKit.followTextSize(g.context, *ALL)
        g.scope.launch(Dispatchers.IO) { runCatching { WidgetKit.offerPreviews(g.context, *ALL) } }
        g.scope.launch {
            val stored = g.store.db.changes.filter { changed -> changed.any { it in TABLES } }.map { }
            val checked = g.sync.state.map { s -> s.mapValues { it.value.lastSuccessAt to it.value.needsReauth } }.distinctUntilChanged().drop(1).map { }
            merge(stored, checked).onStart { emit(Unit) }.conflate().collect {
                // A home screen that can't be reached is no reason to bring the mail down.
                runCatching { keepChecks(g) }
                runCatching { WidgetKit.refresh(g.context, *ALL) }
                delay(3_000)
            }
        }
    }

    /** When each account was last checked is otherwise known only to the process that did it. */
    private suspend fun keepChecks(g: AppGraph) {
        val before = checks(g.context)
        val state = g.sync.state.value
        val ids = g.store.accounts().map { it.id }.toSet()
        val next = Checks(
            ids.mapNotNull { id -> maxOf(before.okAt[id] ?: 0, state[id]?.lastSuccessAt ?: 0).takeIf { it > 0 }?.let { id to it } }.toMap(),
            // While a check is running the last answer stands.
            ids.filter { id -> state[id]?.let { if (it.running) null else it.needsReauth } ?: (id in before.signIn) }.toSet(),
        )
        if (next == before) return
        Snapshot.write(
            g.context, FILE,
            JSONObject().put("ok", JSONObject(next.okAt.mapKeys { it.key.toString() })).put("signIn", JSONArray(next.signIn.toList())).toString(),
        )
    }

    internal fun checks(c: Context): Checks {
        val o = Snapshot.read(c, FILE) ?: return Checks()
        val ok = o.optJSONObject("ok") ?: JSONObject()
        val signIn = o.optJSONArray("signIn") ?: JSONArray()
        return Checks(ok.keys().asSequence().mapNotNull { k -> k.toLongOrNull()?.let { it to ok.optLong(k) } }.toMap(), (0 until signIn.length()).map { signIn.optLong(it) }.toSet())
    }
}

/** Off the main thread already (KitWidget), so waiting for the store here holds nobody up. */
abstract class MailWidget : KitWidget() {
    override fun face(c: Context, widgetId: Int): Face = runBlocking {
        val g = (c.applicationContext as MailApp).graph
        face(Faces(c), MailFacts(g.store, g.search, MailWidgets.checks(c), System.currentTimeMillis(), ZoneId.systemDefault()), c, widgetId)
    }
    protected abstract suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int): Face
    override fun trouble(c: Context): Face = Faces(c).trouble()

    /** Made-up people and subjects, for the launcher's widget list only. */
    protected fun made(c: Context, total: Int, part: Int): ListFacts {
        val names = c.resources.getStringArray(R.array.mw_sample_people)
        val subjects = c.resources.getStringArray(R.array.mw_sample_subjects)
        val newest = names.indices.map { MessageHeader(id = it + 1L, accountId = 1, mailboxId = 1, subject = subjects[it], from = EmailAddress("someone@daryavadi.example", names[it]), category = Category.PEOPLE) }
        return ListFacts(true, total, part, newest, System.currentTimeMillis())
    }

    protected companion object { const val NAMES = "names" }
}

class UnreadWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.unread(facts.unread())
    override fun sample(c: Context): Face = Faces(c).unread(
        UnreadFacts(listOf(InboxFact(1, c.getString(R.string.mw_sample_inbox_1), 8, false), InboxFact(2, c.getString(R.string.mw_sample_inbox_2), 4, false)), 12, 3, System.currentTimeMillis()),
    )
}

class PeopleWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.people(facts.people(), WidgetSwitch.on(c, id, NAMES), WidgetSwitch.press(c, id, NAMES))
    override fun sample(c: Context): Face = Faces(c).people(made(c, 3, 2), true, null)
}

class StarredWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.starred(facts.starred(), WidgetSwitch.on(c, id, NAMES), WidgetSwitch.press(c, id, NAMES))
    override fun sample(c: Context): Face = Faces(c).starred(made(c, 5, 1), true, null)
}

class DayWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.day(facts.day())
    override fun sample(c: Context): Face = Faces(c).day(DayFacts(true, LocalDate.now(), listOf(14, 9, 17, 12, 6, 3, 9), 4, System.currentTimeMillis(), true))
}

class SnoozedWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.snoozed(facts.snoozed())
    override fun sample(c: Context): Face = Faces(c).snoozed(SnoozedFacts(true, 3, tomorrowAtNine()))
    private fun tomorrowAtNine() = LocalDate.now().plusDays(1).atTime(9, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
}

class SendWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.send(facts.send())
    override fun sample(c: Context): Face = Faces(c).send(SendFacts(true, 0, 0, 2, 0, 3))
}

class QuickWidget : MailWidget() {
    override suspend fun face(say: Faces, facts: MailFacts, c: Context, id: Int) = say.quick(facts.hasAccount())
    override fun sample(c: Context): Face = Faces(c).quick(true)
}
