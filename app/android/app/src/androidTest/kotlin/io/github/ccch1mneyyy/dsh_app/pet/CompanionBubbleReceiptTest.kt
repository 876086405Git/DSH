package io.github.ccch1mneyyy.dsh_app.pet

import android.os.SystemClock
import android.test.InstrumentationTestCase
import io.flutter.embedding.engine.loader.ApplicationInfoLoader
import java.util.concurrent.FutureTask

/** Run on an unlocked test emulator with the app's overlay permission enabled. */
@Suppress("DEPRECATION")
class CompanionBubbleReceiptTest : InstrumentationTestCase() {
    private fun <T> onMain(block: () -> T): T {
        val result = FutureTask { block() }
        instrumentation.runOnMainSync(result)
        return result.get()
    }

    private fun awaitWindow(description: String, ready: () -> Boolean) {
        val until = SystemClock.elapsedRealtime() + 5_000
        while (!onMain(ready)) {
            assertTrue(description, SystemClock.elapsedRealtime() < until)
            SystemClock.sleep(20)
        }
    }

    override fun setUp() {
        super.setUp()
        onMain {
            val context = instrumentation.targetContext
            val assets = ApplicationInfoLoader.load(context).flutterAssetsDir
            PetOverlay.init(context) { "$assets/$it" }
            PetOverlay.companionMode(true, "Companion")
            PetOverlay.push(mapOf("packId" to "whale-girl", "active" to true, "reduceMotion" to true))
        }
        awaitWindow("the test pet must be attached") { PetOverlay.status()["showing"] == true }
    }

    override fun tearDown() {
        try {
            onMain {
                PetOverlay.clearCompanion()
                PetOverlay.push(mapOf("packId" to "none"))
                PetOverlay.companionMode(false, null)
            }
        } finally {
            super.tearDown()
        }
    }

    private fun say(id: String) = PetOverlay.companionLine("screen:$id", id, "calm", false)

    fun testDeclinedLineCannotAppearWhenTheOldWindowFinishesDetaching() {
        onMain {
            assertTrue(say("old"))
            PetOverlay.clearCompanion()
            // Window removal confirms on the next main turn. This attempt has no window.
            assertFalse(say("declined"))
        }
        awaitWindow("the old window must release its slot") { PetOverlay.debugState()["pendingRemovals"] == 0 }
        onMain {
            PetOverlay.evaluate()
            assertNull(PetOverlay.debugState()["bubble"])
            assertTrue(say("declined"))
            assertEquals("companion:screen:declined", PetOverlay.debugState()["bubble"])
        }
    }

    fun testNextCompanionLineIsAcknowledgedWhileHerBubbleIsAlreadyShowing() {
        onMain {
            assertTrue(say("first"))
            assertTrue(say("second"))
            assertEquals("companion:screen:second", PetOverlay.debugState()["bubble"])
        }
    }
}
