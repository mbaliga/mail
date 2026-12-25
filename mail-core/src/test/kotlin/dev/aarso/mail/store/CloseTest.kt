package dev.aarso.mail.store

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList

class CloseTest {

    /** Closing used to pull the connection out from under a query still running on the store's own thread. */
    @Test fun closingWhileTheStoreIsBusyBreaksNothing() {
        val errors = CopyOnWriteArrayList<Throwable>()
        repeat(30) { round ->
            val dir = Files.createTempDirectory("close").toFile()
            val store = MailStore(BundledSQLiteDriver(), File(dir, "mail.db").absolutePath)
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + CoroutineExceptionHandler { _, e -> errors += e })
            val jobs = (0 until 8).map { n ->
                scope.launch { var i = 0; while (true) { if (n % 2 == 0) store.putSetting("k$n", "${i++}") else store.setting("k${n - 1}") } }
            }
            Thread.sleep(5L + round % 5)
            store.close()
            runBlocking { withTimeout(10_000) { jobs.joinAll() } }
            scope.cancel()
            dir.deleteRecursively()
        }
        assertEquals("work caught by the close is cancelled, not failed: ${errors.take(3)}", 0, errors.size)
    }
}
