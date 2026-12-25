package dev.aarso.mail.rules

import dev.aarso.mail.store.MailStore
import dev.aarso.mail.sync.Clock
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json

/** One automatic reply per person per account a day: enough to answer, too few for two machines to keep each other going. */
class AutoReplyLimit(private val store: MailStore, private val clock: Clock = Clock.SYSTEM) {
    private val lock = Mutex()
    private val times = MapSerializer(String.serializer(), Long.serializer())

    /** True, and counted, when [address] may get an automatic reply now. */
    suspend fun allow(accountId: Long, address: String): Boolean = lock.withLock {
        val key = "autoreply.$accountId"
        val now = clock.now()
        val recent = store.setting(key)?.let { runCatching { Json.decodeFromString(times, it) }.getOrNull() }.orEmpty().filterValues { now - it < EVERY }
        val who = address.trim().lowercase()
        if (who in recent) return@withLock false
        store.putSetting(key, Json.encodeToString(times, recent + (who to now)))
        true
    }

    private companion object { const val EVERY = 24 * 3_600_000L }
}
