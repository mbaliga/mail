package dev.aarso.mail.sync

import dev.aarso.mail.imap.ImapClient
import dev.aarso.mail.jmap.JmapException
import dev.aarso.mail.mime.MimeBuilder
import dev.aarso.mail.mime.MimeParser
import dev.aarso.mail.mime.OutgoingMessage
import dev.aarso.mail.mime.OutgoingPart
import dev.aarso.mail.model.Account
import dev.aarso.mail.model.Draft
import dev.aarso.mail.model.DraftAttachment
import dev.aarso.mail.model.DraftKind
import dev.aarso.mail.model.Flags
import dev.aarso.mail.model.IncomingProtocol
import dev.aarso.mail.model.Mailbox
import dev.aarso.mail.model.MailboxRole
import dev.aarso.mail.net.AuthenticationException
import dev.aarso.mail.smtp.SmtpException
import dev.aarso.mail.store.MailStore
import dev.aarso.mail.store.OutboxItem
import dev.aarso.mail.store.OutboxState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.IOException

/** Reads a draft attachment's bytes (a content:// URI on Android, a file in tests). */
fun interface AttachmentLoader {
    suspend fun load(attachment: DraftAttachment): ByteArray
}

/** [unsure]: handed to the server with no answer. They stay where they are until a person decides. */
data class SendResult(val sent: Int, val failed: List<Pair<OutboxItem, String>>, val unsure: List<OutboxItem> = emptyList())

/** A file that was to go with a message can no longer be read. Trying again by itself will not bring it back. */
private class AttachmentGone(name: String, cause: Exception) : IOException("Couldn't read $name. Edit the message and attach it again.", cause)

/**
 * Outgoing mail: queue, hold for the undo window or the scheduled time, send, file the Sent copy,
 * mark what it answered, and remember who was written to.
 *
 * Undo-send and send-later are the same mechanism — an outbox row whose `send_at` is in the future
 * — so "undo" is simply taking the row back before it is due, and nothing can half-send.
 *
 * Two rules hold throughout. A message leaves this table only once the server has it and a copy is
 * filed, or a person takes it out. And it is offered to a server again only when it is certain that
 * the last one did not take it: up to the last line of the message that is certain, after it only an
 * answer is. With no answer the row waits as [OutboxState.UNSURE] for a person, or for the message to
 * turn up on the server.
 */
class Outbox(
    private val store: MailStore,
    private val connector: AccountConnector,
    private val actions: MailActions,
    private val loader: AttachmentLoader,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val oneRun = Mutex()

    /** Queue [draft]; it goes out at its own sendAt, or after [undoSeconds] — whichever is later. */
    suspend fun queue(draft: Draft, undoSeconds: Int): Long {
        val now = clock.now()
        val at = maxOf(draft.sendAt, now + undoSeconds * 1000L)
        // Into the outbox first: stopped in between, the message is there twice rather than nowhere.
        val id = store.enqueueOutgoing(draft.copy(updatedAt = now), at, now)
        if (draft.id > 0) store.deleteDraft(draft.id)
        return id
    }

    /** Take a message back to edit it: queued, failed, or of unknown fate. Null while it is on its way or once it has gone. */
    suspend fun recall(outboxId: Long): Draft? = store.takeBackOutgoing(outboxId, clock.now())

    /** The person asked for one that stopped to be sent again. It keeps its Message-ID. */
    suspend fun sendAgain(outboxId: Long): Boolean = store.requeueOutgoing(outboxId, clock.now())

    /** The person does not want it sent. */
    suspend fun discard(outboxId: Long): Boolean = store.discardOutgoing(outboxId)

    /**
     * Settle what an earlier run left halfway because the app was stopped: what was still being prepared goes back in
     * the queue, what had been handed over becomes unsure. Returns the newly unsure ones.
     */
    suspend fun recover(): List<OutboxItem> = oneRun.withLock { settle() }

    /** Only while holding [oneRun]: then nothing is really on its way, whatever a row says. */
    private suspend fun settle(): List<OutboxItem> {
        val unsure = ArrayList<OutboxItem>()
        for (item in store.outbox()) when (item.state) {
            OutboxState.PREPARING -> store.setOutboxState(item.id, OutboxState.QUEUED, item.lastError)
            OutboxState.SENDING -> if (!arrived(item)) {
                store.setOutboxState(item.id, OutboxState.UNSURE)
                unsure += item
            }
            OutboxState.UNSURE -> arrived(item)
        }
        return unsure
    }

    /** True, and the row is done with, when the server has meanwhile shown the message. */
    private suspend fun arrived(item: OutboxItem): Boolean {
        val messageId = item.messageId ?: return false
        if (!store.onServer(item.draft.accountId, messageId)) return false
        afterSend(item.draft, messageId, item.sendAt)
        store.removeOutgoing(item.id)
        return true
    }

    /** Two runs never overlap: the second waits, then sees only what the first left. */
    suspend fun sendDue(): SendResult = oneRun.withLock {
        val unsure = ArrayList(settle())
        var sent = 0
        val failed = ArrayList<Pair<OutboxItem, String>>()
        for (item in store.dueOutgoing(clock.now())) {
            val account = store.account(item.draft.accountId) ?: continue
            if (arrived(item)) { sent++; continue }
            val messageId = item.messageId ?: MimeBuilder.newMessageId(item.draft.from.address, clock.now())
            if (!store.claimOutgoing(item.id, messageId)) continue
            var handedOver = false
            suspend fun fail(text: String) {
                store.setOutboxState(item.id, OutboxState.FAILED, text)
                failed += item to text
            }
            suspend fun noAnswer() {
                store.setOutboxState(item.id, OutboxState.UNSURE)
                unsure += item
            }
            try {
                send(account, item.id, item.draft, messageId) {
                    store.setOutboxState(item.id, OutboxState.SENDING)
                    handedOver = true
                }
                sent++
            } catch (e: CancellationException) {
                throw e // The next run settles the row by the state it is in.
            } catch (e: AttachmentGone) {
                fail(e.message!!)
            } catch (e: SmtpException) {
                if (e.permanent) fail(e.text) else if (!retry(item, e)) failed += item to e.text
            } catch (e: JmapException) {
                when {
                    !handedOver -> if (!retry(item, e)) failed += item to e.message.orEmpty()
                    e.type == "serverPartialFail" -> noAnswer()
                    else -> fail(e.message ?: "The server refused it")
                }
            } catch (e: Exception) {
                when {
                    handedOver && e !is AuthenticationException -> noAnswer()
                    e is IOException -> if (!retry(item, e)) failed += item to (e.message ?: "No connection")
                    else -> fail(e.message ?: "It could not be prepared")
                }
            }
        }
        for (item in store.dueOutgoing(clock.now(), OutboxState.FILING)) fileCopy(item)
        SendResult(sent, failed, unsure)
    }

    /** Certainly not sent: queue it for later. False when it has now been tried often enough and counts as failed. */
    private suspend fun retry(item: OutboxItem, e: Exception): Boolean {
        val again = item.attempts < 8
        if (again) store.setOutboxState(item.id, OutboxState.QUEUED, e.message, clock.now() + backoff(item.attempts))
        else store.setOutboxState(item.id, OutboxState.FAILED, e.message)
        return again
    }

    private fun backoff(attempts: Int): Long = 60_000L shl attempts.coerceAtMost(6)

    private suspend fun build(draft: Draft, now: Long, messageId: String): OutgoingMessage = OutgoingMessage(
        from = draft.from,
        to = draft.to, cc = draft.cc, bcc = draft.bcc, replyTo = draft.replyTo,
        subject = draft.subject,
        text = draft.textBody,
        html = draft.htmlBody,
        parts = draft.attachments.map { a ->
            val bytes = try { loader.load(a) } catch (e: CancellationException) { throw e } catch (e: Exception) { throw AttachmentGone(a.fileName, e) }
            OutgoingPart(a.fileName, a.mimeType, bytes, a.inline, a.contentId)
        },
        inReplyTo = draft.inReplyTo,
        references = draft.references,
        dateMillis = now,
        messageId = messageId,
        requestReadReceipt = draft.requestReadReceipt,
        // RFC 3834: a reply no person wrote says so, and well-behaved machines do not answer it.
        extraHeaders = if (draft.automatic) listOf("Auto-Submitted" to "auto-replied", "X-Auto-Response-Suppress" to "All") else emptyList(),
    )

    private suspend fun send(account: Account, id: Long, draft: Draft, messageId: String, onHandOver: suspend () -> Unit) {
        val now = clock.now()
        val msg = build(draft, now, messageId)
        val recipients = msg.allRecipients.map { it.address }
        if (account.protocol == IncomingProtocol.JMAP && account.outgoing == null) {
            val jmap = connector.jmap(account)
            val identity = jmap.identities().let { ids -> ids.firstOrNull { it.second.normalized == draft.from.normalized } ?: ids.firstOrNull() }
                ?: throw SmtpException(550, "No sending identity on this account")
            val drafts = store.mailboxByRole(account.id, MailboxRole.DRAFTS) ?: throw SmtpException(550, "No Drafts mailbox")
            val sent = store.mailboxByRole(account.id, MailboxRole.SENT)
            // The server moves its own copy to Sent, so there is nothing left to file.
            jmap.send(MimeBuilder.build(msg, includeBcc = true), identity.first, drafts.remoteId, sent?.remoteId, draft.from.address, recipients, onHandOver)
            store.removeOutgoing(id)
        } else {
            val smtp = connector.smtp(account)
            try {
                smtp.send(msg.from.address, recipients, MimeBuilder.build(msg, includeBcc = false), onHandOver)
                store.acceptedOutgoing(id, MimeBuilder.build(msg, includeBcc = true), now)
            } finally {
                smtp.quit()
            }
        }
        afterSend(draft, messageId, now)
    }

    /**
     * Put the copy of a sent message where the person will look for it. The row holds the message until that is done,
     * however long the server stays away.
     */
    private suspend fun fileCopy(item: OutboxItem) {
        val account = store.account(item.draft.accountId) ?: return
        val raw = store.outgoingRaw(item.id) ?: return store.removeOutgoing(item.id)
        try {
            when (account.protocol) {
                IncomingProtocol.IMAP -> appendToSent(account, item, raw)
                IncomingProtocol.JMAP -> connector.jmap(account).file(raw, store.mailboxByRole(account.id, MailboxRole.SENT)?.remoteId ?: throw IOException("No Sent folder yet"))
                IncomingProtocol.POP3 -> keepHere(account, item, raw)
            }
            store.removeOutgoing(item.id)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            store.setOutboxState(item.id, OutboxState.FILING, e.message, clock.now() + backoff(item.attempts))
        }
    }

    /**
     * Gmail and Microsoft file a Sent copy themselves; most other servers do not. Rather than guess
     * per provider (and either lose the copy or duplicate it), look for this Message-ID in Sent and
     * append only if the server did not already put it there.
     */
    private suspend fun appendToSent(account: Account, item: OutboxItem, raw: ByteArray) {
        val imap = connector.imap(account)
        try {
            val folder = store.mailboxByRole(account.id, MailboxRole.SENT)?.remoteId ?: makeSentFolder(account, imap)
            if (item.attempts == 0) delay(1500)
            imap.select(folder)
            val found = imap.uidSearch(listOf(ImapClient.Part.Text("HEADER Message-ID "), imap.searchString(item.messageId.orEmpty())))
            if (found.isEmpty()) imap.append(folder, raw, listOf("\\Seen"), item.acceptedAt)
        } finally {
            imap.logout()
        }
    }

    /** A server with no Sent folder gets one, beside the folders it has. */
    private suspend fun makeSentFolder(account: Account, imap: ImapClient): String {
        val listed = imap.list().map { Mapping.mailbox(account.id, it, imap.isGmail) }
        listed.firstOrNull { it.role == MailboxRole.SENT }?.let { return it.remoteId }
        val others = listed.filter { !it.remoteId.equals("INBOX", true) }
        val delimiter = listed.firstNotNullOfOrNull { it.delimiter }
        val underInbox = delimiter != null && others.isNotEmpty() && others.all { it.remoteId.startsWith("INBOX$delimiter", true) }
        val name = if (underInbox) "INBOX${delimiter}Sent" else "Sent"
        imap.create(name)
        return name
    }

    /** POP3 has no folders on the server: the copy lives on this phone, whole, so its attachments still open. */
    private suspend fun keepHere(account: Account, item: OutboxItem, raw: ByteArray) {
        val box = store.mailboxByRole(account.id, MailboxRole.SENT)
            ?: store.upsertMailboxes(account.id, listOf(Mailbox(accountId = account.id, remoteId = "local:sent", name = "Sent", role = MailboxRole.SENT)), removeOthers = false)
                .first { it.role == MailboxRole.SENT }
        val parsed = MimeParser.parse(raw)
        val h = Mapping.header(account.id, box.id, "sent-${item.messageId}", parsed, item.acceptedAt, raw.size.toLong()).copy(remoteId = null, flags = Flags.SEEN)
        val thread = store.threadKeyFor(account.id, (listOfNotNull(h.inReplyTo) + h.references.reversed()).distinct())
        val stored = store.insertMessages(listOf(if (thread != null) h.copy(threadKey = thread) else h)).first()
        store.saveBody(parsed.toBody(stored.id, clock.now()), stored)
        store.saveLocalRaw(stored.id, raw)
        store.recountMailboxes(account.id)
    }

    /** The message is out; whatever goes wrong here must not make it look unsent. */
    private suspend fun afterSend(draft: Draft, messageId: String, at: Long) {
        try {
            draft.sourceMessageId?.let { source ->
                val flag = if (draft.kind == DraftKind.FORWARD) Flags.FORWARDED else Flags.ANSWERED
                actions.setFlags(listOf(source), add = flag, remove = 0, label = "Answered")
            }
            store.recordContacts(draft.to + draft.cc + draft.bcc, sentByMe = true, at = at)
            if (draft.followUpAt > 0) store.addReminder(draft.sourceMessageId ?: 0, "followup", draft.followUpAt, messageId)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
        }
    }
}
