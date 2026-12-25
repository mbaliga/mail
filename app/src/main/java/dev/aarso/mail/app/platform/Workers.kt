package dev.aarso.mail.app.platform

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import dev.aarso.mail.app.MailApp
import dev.aarso.mail.net.AuthenticationException
import java.util.concurrent.TimeUnit

/**
 * Everything that runs without the app on screen, as WorkManager jobs:
 *
 * - **sync**: periodic (the person's interval, 15 minutes minimum) plus one-shot "now" runs;
 * - **flush**: pushes queued local changes a moment after a burst of actions, so archiving 2,000
 *   messages is one round of server commands rather than 2,000;
 * - **outbox**: sends what is due (after the undo window, or at a scheduled send time);
 * - **reminders**: snoozes coming back and follow-ups with no reply.
 *
 * All of it is idempotent: a job that runs twice does the work once, because every step reads the
 * store's own state (pending ops, outbox rows, reminder rows) rather than its input data.
 */
object Work {
    private const val PERIODIC = "sync.periodic"
    private const val SYNC_NOW = "sync.now"
    private const val FLUSH = "flush"
    private const val OUTBOX = "outbox"
    private const val REMINDERS = "reminders"
    private const val RULES = "rules.scheduled"

    private val online = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    fun schedulePeriodic(context: Context, minutes: Int) {
        val req = PeriodicWorkRequestBuilder<SyncWorker>(minutes.coerceAtLeast(15).toLong(), TimeUnit.MINUTES)
            .setConstraints(online)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.UPDATE, req)
    }

    fun syncNow(context: Context, accountId: Long? = null, inboxOnly: Boolean = false) {
        val req = OneTimeWorkRequestBuilder<SyncWorker>()
            .setConstraints(online)
            .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            .setInputData(workDataOf(KEY_ACCOUNT to (accountId ?: -1L), KEY_INBOX_ONLY to inboxOnly))
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(SYNC_NOW + (accountId ?: ""), ExistingWorkPolicy.KEEP, req)
    }

    /** Debounced: each new action pushes the flush back by [delaySeconds], so a burst becomes one run. */
    fun flushSoon(context: Context, accountIds: Set<Long>, delaySeconds: Long = 3) {
        val req = OneTimeWorkRequestBuilder<FlushWorker>()
            .setConstraints(online)
            .setInitialDelay(delaySeconds, TimeUnit.SECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .setInputData(workDataOf(KEY_ACCOUNTS to accountIds.toLongArray()))
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(FLUSH, ExistingWorkPolicy.REPLACE, req)
    }

    /** Wake the outbox at [at] (epoch ms) — the end of the undo window or a scheduled send. */
    fun sendAt(context: Context, at: Long) {
        val delay = (at - System.currentTimeMillis()).coerceAtLeast(0)
        val req = OneTimeWorkRequestBuilder<OutboxWorker>()
            .setConstraints(online)
            .setInitialDelay(delay, TimeUnit.MILLISECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(OUTBOX, ExistingWorkPolicy.REPLACE, req)
    }

    /**
     * Scheduled rules ("every night, archive newsletters older than a week") get their own periodic job, waking as often as the
     * shortest rule needs (15 minutes at the least), or not at all when no rule is scheduled. It never runs on a low battery,
     * and [RuleWorker] sits a round out while Battery Saver is on.
     */
    fun scheduleRules(context: Context, everyMinutes: Int?) {
        val wm = WorkManager.getInstance(context)
        if (everyMinutes == null) { wm.cancelUniqueWork(RULES); return }
        val req = PeriodicWorkRequestBuilder<RuleWorker>(everyMinutes.coerceAtLeast(15).toLong(), TimeUnit.MINUTES)
            .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 5, TimeUnit.MINUTES)
            .build()
        wm.enqueueUniquePeriodicWork(RULES, ExistingPeriodicWorkPolicy.UPDATE, req)
    }

    fun remindAt(context: Context, at: Long) {
        val delay = (at - System.currentTimeMillis()).coerceAtLeast(0)
        val req = OneTimeWorkRequestBuilder<ReminderWorker>().setInitialDelay(delay, TimeUnit.MILLISECONDS).build()
        WorkManager.getInstance(context).enqueueUniqueWork(REMINDERS, ExistingWorkPolicy.REPLACE, req)
    }

    internal const val KEY_ACCOUNT = "account"
    internal const val KEY_ACCOUNTS = "accounts"
    internal const val KEY_INBOX_ONLY = "inboxOnly"
}

private val Context.graph get() = (applicationContext as MailApp).graph

class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val g = applicationContext.graph
        val accountId = inputData.getLong(Work.KEY_ACCOUNT, -1)
        val inboxOnly = inputData.getBoolean(Work.KEY_INBOX_ONLY, false)
        val reports = if (accountId > 0) {
            listOfNotNull(g.store.account(accountId)?.let { g.sync.sync(it, inboxOnly) })
        } else g.sync.syncAll(inboxOnly)
        g.afterSync()
        // A wrong password will not fix itself on retry; a dropped connection might.
        val transient = reports.any { it.error != null && it.error !is AuthenticationException }
        return if (transient && runAttemptCount < 3) Result.retry() else Result.success()
    }
}

class FlushWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val g = applicationContext.graph
        val ids = inputData.getLongArray(Work.KEY_ACCOUNTS)?.toSet().orEmpty()
        val accounts = g.store.accounts().filter { it.enabled && (ids.isEmpty() || it.id in ids) }
        var failed = false
        for (a in accounts) {
            runCatching { g.sync.flushOps(a) }.onFailure { failed = true }
        }
        // Ops that failed stay queued with their own backoff; the next sync flushes them too.
        return if (failed && g.store.pendingOpCount() > 0 && runAttemptCount < 5) Result.retry() else Result.success()
    }
}

class OutboxWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    // Another message queued now replaces this run. One already on its way to the server is finished first:
    // stopped halfway, nobody would know whether it went.
    override suspend fun doWork(): Result = withContext(NonCancellable) {
        val g = applicationContext.graph
        val result = g.outbox.sendDue()
        for ((item, error) in result.failed) g.notifier.notifySendFailed(item.draft.subject.ifBlank { "(no subject)" }, error)
        for (item in result.unsure) g.notifier.notifySendUnsure(item.draft.subject.ifBlank { "(no subject)" })
        g.scheduleOutbox()
        Result.success()
    }
}

class ReminderWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        applicationContext.graph.runReminders()
        return Result.success()
    }
}

/** Runs the scheduled rules that are due. Idempotent: "due" is read from each rule's own last-run time. */
class RuleWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val power = applicationContext.getSystemService(android.os.PowerManager::class.java)
        if (power?.isPowerSaveMode == true) return Result.success() // Battery Saver: skip this round, the next one will catch up
        applicationContext.graph.rules.runScheduled()
        return Result.success()
    }
}
