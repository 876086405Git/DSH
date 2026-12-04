package io.github.ccch1mneyyy.dsh_app.pet

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.test.InstrumentationTestCase
import io.flutter.embedding.engine.loader.ApplicationInfoLoader
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/** Run on an unlocked test emulator with the app's overlay permission enabled. */
@Suppress("DEPRECATION")
class CompanionReadingExpiryTest : InstrumentationTestCase() {
    private fun <T> onMain(block: () -> T): T {
        val task = FutureTask { block() }
        instrumentation.runOnMainSync(task)
        return task.get()
    }

    private fun awaitWindow(message: String, ready: () -> Boolean) {
        val until = SystemClock.uptimeMillis() + 5_000
        while (!onMain(ready)) {
            assertTrue(message, SystemClock.uptimeMillis() < until)
            SystemClock.sleep(20)
        }
    }

    fun testEvaluationQueuedBeforeExpiryKeepsTheLineUntilItsReadCallback() {
        val handler = Handler(Looper.getMainLooper())
        // A one-character screen line has the minimum eight-second reading time.
        val readingMs = 8_000L
        var submittedAt = 0L
        val beforeExpiry = FutureTask {
            // This callback was queued first. Cross the nominal deadline while it is running,
            // then ask the same question as an overlay poll, before the read callback can run.
            val remaining = submittedAt + readingMs + 1 - SystemClock.uptimeMillis()
            if (remaining > 0) SystemClock.sleep(remaining)
            PetOverlay.evaluate()
            PetOverlay.status()["companionLineVisible"] == true
        }
        try {
            onMain {
                val context = instrumentation.targetContext
                val assets = ApplicationInfoLoader.load(context).flutterAssetsDir
                PetOverlay.init(context) { "$assets/$it" }
                PetOverlay.companionMode(true, "Companion")
                PetOverlay.push(mapOf("packId" to "whale-girl", "active" to true, "reduceMotion" to true))
            }
            awaitWindow("the test pet must be attached") { PetOverlay.status()["showing"] == true }
            onMain {
                handler.postAtTime(beforeExpiry, SystemClock.uptimeMillis() + readingMs)
                assertTrue(PetOverlay.companionLine("screen:clock", "哦", "calm", false))
                submittedAt = SystemClock.uptimeMillis()
            }
            assertTrue("an overlay poll must preserve the line until its expiry callback",
                beforeExpiry.get(20, TimeUnit.SECONDS))
            awaitWindow("the read callback must retire the line") {
                PetOverlay.status()["companionLineVisible"] == false
            }
        } finally {
            handler.removeCallbacks(beforeExpiry)
            onMain {
                PetOverlay.clearCompanion()
                PetOverlay.push(mapOf("packId" to "none"))
                PetOverlay.companionMode(false, null)
            }
        }
    }
}
