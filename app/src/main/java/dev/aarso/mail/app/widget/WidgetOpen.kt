package dev.aarso.mail.app.widget

import com.asystemofcells.cellshell.RoomEdge
import dev.aarso.mail.app.ui.Screen
import dev.aarso.mail.model.Account
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Where a press on a widget goes. Every press carries one of these words, and anything else is ignored. */
object WidgetOpen {
    const val HOME = "home"
    const val SETUP = "setup"
    const val UNREAD = "unread"
    const val PEOPLE = "people"
    const val STARRED = "starred"
    const val SNOOZED = "snoozed"
    const val SENT = "sent"
    const val OUTBOX = "outbox"
    const val DRAFTS = "drafts"
    const val WRITE = "write"
    const val FIND = "find"
    fun day(day: LocalDate) = "day:$day"
    fun inbox(accountId: Long) = "inbox:$accountId"
    fun signIn(accountId: Long) = "signin:$accountId"
    fun message(id: Long) = "message:$id"

    sealed interface To {
        data class Page(val screen: Screen) : To
        data class Room(val edge: RoomEdge) : To
        /** A new, empty message. */
        data object Write : To
    }

    /** Null for a word that isn't on the list, an account that is gone, or a number that isn't one. */
    fun read(what: String?, accounts: List<Account>, zone: ZoneId = ZoneId.systemDefault()): To? {
        val word = what?.takeIf { it.length <= 40 } ?: return null
        val name = word.substringBefore(':')
        val rest = word.substringAfter(':', "")
        val account = rest.toLongOrNull()?.let { id -> accounts.firstOrNull { it.id == id } }
        val to = when {
            name == "day" -> runCatching { LocalDate.parse(rest) }.getOrNull()
                ?.let { list(it.format(DateTimeFormatter.ofPattern("EEE d MMM")), WidgetQueries.day(it, zone)) }
            name == "inbox" -> account?.let { To.Page(Screen.Mailbox(MailFacts.names(accounts).getValue(it.id), "in:inbox", setOf(it.id))) }
            name == "signin" -> account?.let { To.Page(Screen.AccountSetup(it.id)) }
            name == "message" -> rest.toLongOrNull()?.takeIf { it > 0 }?.let { To.Page(Screen.Reader(it)) }
            else -> when (word) {
                HOME -> To.Room(RoomEdge.HOME)
                SETUP -> To.Page(Screen.AccountSetup())
                UNREAD -> list("Unread", WidgetQueries.UNREAD)
                PEOPLE -> list("Unread from people", WidgetQueries.PEOPLE)
                STARRED -> list("Starred", WidgetQueries.STARRED)
                SNOOZED -> list("Snoozed", WidgetQueries.SNOOZED)
                SENT -> list("Sent", "in:sent")
                OUTBOX -> To.Page(Screen.Outbox)
                DRAFTS -> To.Room(RoomEdge.BOTTOM)
                WRITE -> To.Write
                FIND -> To.Room(RoomEdge.RIGHT)
                else -> null
            }
        }
        // Without an account every screen but this one is empty.
        return if (to != null && accounts.isEmpty()) To.Page(Screen.AccountSetup()) else to
    }

    private fun list(title: String, query: String) = To.Page(Screen.Mailbox(title, query))
}
