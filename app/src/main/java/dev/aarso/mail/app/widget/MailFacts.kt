package dev.aarso.mail.app.widget

import dev.aarso.mail.discovery.Providers
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.Category
import dev.aarso.mail.model.MessageHeader
import dev.aarso.mail.search.MailSearch
import dev.aarso.mail.search.SearchScope
import dev.aarso.mail.store.MailStore
import dev.aarso.mail.store.OutboxState
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** The lists behind the widgets, in the app's own query language, so a press opens exactly what was counted. */
object WidgetQueries {
    const val UNREAD = "in:inbox is:unread -is:mine"
    const val PEOPLE = "$UNREAD is:person -is:muted"
    const val STARRED = "is:starred"
    const val SNOOZED = "is:snoozed"

    /** Everything that arrived on [day] and is not in Spam or Trash, wherever it was filed since. */
    fun day(day: LocalDate, zone: ZoneId): String = "-is:mine ts:>=${start(day, zone)} ts:<${start(day.plusDays(1), zone)}"

    fun start(day: LocalDate, zone: ZoneId): Long = day.atStartOfDay(zone).toInstant().toEpochMilli()
}

/** What the last check of each account came to, kept because a widget outlives the process that did the checking. */
data class Checks(val okAt: Map<Long, Long> = emptyMap(), val signIn: Set<Long> = emptySet())

data class InboxFact(val accountId: Long, val name: String, val unread: Int, val signIn: Boolean)

/** [checkedAt]: the oldest last check among the accounts, so the time shown is true for every number. 0 = one was never checked. */
data class UnreadFacts(val inboxes: List<InboxFact>, val unread: Int, val people: Int, val checkedAt: Long)

data class ListFacts(val hasAccount: Boolean, val total: Int, val part: Int, val newest: List<MessageHeader>, val checkedAt: Long)

/** [arrived]: one count a day, today last. Only days the phone keeps mail for. */
data class DayFacts(val hasAccount: Boolean, val day: LocalDate, val arrived: List<Int>, val unread: Int, val checkedAt: Long, val checkedToday: Boolean)

data class LaterFacts(val hasAccount: Boolean, val snoozed: Int, val nextBack: Long, val reminders: Int, val nextReminder: Long)

data class SendFacts(val hasAccount: Boolean, val notSent: Int, val unsure: Int, val waiting: Int, val nextSend: Long, val drafts: Int)

/** Reads the store for the widgets. No Android here: what a widget knows is tested on a plain JVM. */
class MailFacts(private val store: MailStore, private val search: MailSearch, private val checks: Checks, private val now: Long, private val zone: ZoneId) {

    private suspend fun count(query: String): Int = search.count(search.parse(query, natural = false))

    private suspend fun checkedAt(accounts: List<Account>): Long {
        val seen = store.mailboxes().groupBy { it.accountId }.mapValues { (_, boxes) -> boxes.maxOf { it.lastSyncAt } }
        return accounts.filter { it.enabled }.minOfOrNull { maxOf(checks.okAt[it.id] ?: 0, seen[it.id] ?: 0) } ?: 0
    }

    suspend fun hasAccount(): Boolean = store.accounts().isNotEmpty()

    suspend fun unread(): UnreadFacts {
        val accounts = store.accounts()
        val by = search.groupCounts(search.parse(WidgetQueries.UNREAD, natural = false), SearchScope(), "m.account_id")
        val names = names(accounts)
        val inboxes = accounts.map { InboxFact(it.id, names.getValue(it.id), by[it.id.toString()]?.first ?: 0, it.enabled && it.id in checks.signIn) }
        return UnreadFacts(inboxes, inboxes.sumOf { it.unread }, count(WidgetQueries.PEOPLE), checkedAt(accounts))
    }

    suspend fun people(): ListFacts = list(WidgetQueries.PEOPLE, "${WidgetQueries.PEOPLE} category:${Category.REPLIES.key}")

    suspend fun starred(): ListFacts = list(WidgetQueries.STARRED, "${WidgetQueries.STARRED} is:unread")

    private suspend fun list(query: String, part: String): ListFacts {
        val accounts = store.accounts()
        val found = search.search(search.parse(query, natural = false), limit = MOST_ROWS)
        val total = found.total ?: found.headers.size
        return ListFacts(accounts.isNotEmpty(), total, if (total == 0) 0 else count(part), found.headers, checkedAt(accounts))
    }

    suspend fun day(): DayFacts {
        val accounts = store.accounts()
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val kept = accounts.minOfOrNull { it.sync.windowDays } ?: DAYS
        val arrived = (minOf(DAYS, kept).coerceAtLeast(1) - 1 downTo 0).map { count(WidgetQueries.day(today.minusDays(it.toLong()), zone)) }
        val checked = checkedAt(accounts)
        return DayFacts(accounts.isNotEmpty(), today, arrived, count(WidgetQueries.day(today, zone) + " is:unread"), checked, checked >= WidgetQueries.start(today, zone))
    }

    suspend fun later(): LaterFacts {
        val snoozed = search.search(search.parse(WidgetQueries.SNOOZED, natural = false), limit = 500)
        val replies = store.dueReminders(Long.MAX_VALUE).filter { it.kind == "followup" && it.dueAt > now }
        return LaterFacts(
            store.accounts().isNotEmpty(), snoozed.total ?: snoozed.headers.size, snoozed.headers.minOfOrNull { it.snoozedUntil } ?: 0,
            replies.size, replies.minOfOrNull { it.dueAt } ?: 0,
        )
    }

    suspend fun send(): SendFacts {
        val out = store.outbox()
        // FILING is sent already: only the copy for the Sent folder is missing.
        val waiting = out.filter { it.state == OutboxState.QUEUED || it.state == OutboxState.PREPARING || it.state == OutboxState.SENDING }
        return SendFacts(
            store.accounts().isNotEmpty(), out.count { it.state == OutboxState.FAILED }, out.count { it.state == OutboxState.UNSURE },
            waiting.size, waiting.minOfOrNull { it.sendAt }?.takeIf { it > now + 60_000 } ?: 0,
            store.drafts().size,
        )
    }

    companion object {
        const val DAYS = 7
        const val MOST_ROWS = 8

        /**
         * What to call each inbox where anyone may be looking: the provider, or the part of the address after the @.
         * Two alike are numbered. Never the address itself, and never the person's name.
         */
        fun names(accounts: List<Account>): Map<Long, String> {
            val plain = accounts.associate { it.id to (Providers.byId(it.providerId)?.name ?: it.email.substringAfterLast('@').ifBlank { it.providerId }) }
            return accounts.associate { a ->
                val name = plain.getValue(a.id)
                val alike = accounts.filter { plain[it.id] == name }
                a.id to if (alike.size == 1) name else "$name ${alike.indexOf(a) + 1}"
            }
        }
    }
}
