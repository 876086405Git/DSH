package io.github.ccch1mneyyy.dsh_app.phone

import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/** Real Core/Gate/Tasks: consent belongs between native phases and to the same original input. */
class PhoneSearchSubmitContinuationTest {
    private val tasks = PhoneTasks()
    private var policies = PhonePolicies()
    private var decision = Decision.ALLOW_ONCE
    private var onConfirm: () -> Unit = {}
    private val questions = mutableListOf<ConfirmRequest>()
    private var driverActive = false
    private var writes = 0
    private var submits = 0
    private var closes = 0
    private var inputApplied = true
    private var original = TargetInfo("s1", 1, "输入框", "Search", "example.app", "Example",
        false, false, true, viewId = "example.app:id/query", inputLabel = "Search", isSearchField = true)
    private var actual = original.copy(isSearchField = false)
    private var completion: (() -> Boolean) -> ActionResult = { allowed ->
        assertTrue(allowed())
        if (!inputApplied) writes++
        submits++
        ActionResult(true, "submitted original")
    }
    private val driver = object : PhoneDriver {
        override val screen = PhoneScreen.MAIN
        override fun availability() = Availability(true)
        override fun foregroundPackage() = original.packageName
        override fun observe(detail: Boolean, image: Boolean) = ScreenSnapshot("s1", "screen", "Example", "example.app")
        override fun target(screenId: String, elementId: Int) = original
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
        override fun perform(action: PhoneAction): ActionResult {
            driverActive = true
            try {
                assertTrue((action as PhoneAction.Type).requiresSearchSubmit?.invoke() == true)
                if (inputApplied) writes++
                return ActionResult(false, "await ordinary submit", pendingSearchSubmit = object : PendingSearchSubmit {
                    override val target = actual
                    override val inputApplied = this@PhoneSearchSubmitContinuationTest.inputApplied
                    override fun perform(allowed: () -> Boolean) = completion(allowed)
                    override fun close() { closes++ }
                })
            } finally { driverActive = false }
        }
        override fun open(target: PhoneAppIdentity) = error("unused")
    }
    private val core = PhoneCore(object : PhoneEnv {
        override fun enabled() = true
        override fun policies() = policies
        override fun isLocked() = false
        override fun gate() = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                assertFalse("native dispatch must release its locks before asking", driverActive)
                questions += request
                onConfirm()
                return decision
            }
            override fun handoff(reason: String, timeoutMs: Long) = error("unused")
            override fun status(text: String?) {}
        }
        override fun driver(screen: PhoneScreen) = driver.takeIf { screen == PhoneScreen.MAIN }
        override fun a11yState() = A11yState.CONNECTED
        override fun backgroundUnavailable() = "unavailable"
        override fun zone() = ZoneId.of("UTC")
        override fun notifyFix(kind: String) {}
        override fun sleep(ms: Long) {}
        override fun system(): SystemApi = error("unused")
    }, tasks, ActionLog())

    @After fun close() = core.worker.shutdown()

    private fun submit(): ToolOutput {
        tasks.begin(); tasks.approve("example.app")
        return core.call(PhoneToolCatalog.TYPE,
            mapOf("screen" to "s1", "id" to 1, "text" to "coffee", "submit" to true))
    }

    @Test fun changedSearchActuallyAsksAndOnlyCompletesSubmit() {
        val result = submit()
        assertFalse(result.toString(), result.isError)
        assertEquals(1, questions.size)
        assertEquals("example.app", questions.single().packageName)
        assertTrue(questions.single().sentence.contains("Search"))
        assertTrue(questions.single().sentence.contains("仅发送 / 提交这些现有文字"))
        assertEquals(1, writes)
        assertEquals(1, submits)
        assertEquals(1, closes)
    }

    @Test fun changeBeforeTextAsksBeforeTheOnlyWrite() {
        inputApplied = false
        onConfirm = { assertEquals(0, writes) }
        assertFalse(submit().isError)
        assertEquals(1, questions.size)
        assertEquals(1, writes)
        assertEquals(1, submits)
        assertEquals(1, closes)
    }

    @Test fun deniedOrdinarySubmitKeepsTextAndReleasesTheWitness() {
        decision = Decision.DENY
        val result = submit()
        assertTrue(result.isError)
        assertTrue(result.text.contains("文字已输入"))
        assertEquals(1, questions.size)
        assertEquals(1, writes)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun unavailableConfirmationCannotContinue() {
        decision = Decision.UNAVAILABLE
        assertTrue(submit().isError)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun timedOutConfirmationCannotContinue() {
        decision = Decision.TIMEOUT
        assertTrue(submit().isError)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun stoppingDuringConfirmationReleasesWithoutSubmit() {
        onConfirm = { tasks.stop("test stop") }
        val out = submit()
        assertTrue(out.isError)
        assertTrue(out.text, out.text.contains("文字输入阶段已获系统确认"))
        assertFalse(out.text, out.text.contains("输入操作已获系统确认"))
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    private fun interruptCallerWaitingForSubmit(applied: Boolean) {
        inputApplied = applied
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val caller = AtomicReference<Thread>()
        val pool = Executors.newSingleThreadExecutor()
        onConfirm = {
            entered.countDown()
            while (release.count != 0L) {
                try { release.await() } catch (_: InterruptedException) { /* The card has not returned. */ }
            }
        }
        try {
            val future = pool.submit<ToolOutput> {
                caller.set(Thread.currentThread())
                submit()
            }
            assertTrue("submit consent not reached", entered.await(5, TimeUnit.SECONDS))
            tasks.stop("test stop")
            checkNotNull(caller.get()).interrupt()
            val out = future.get(5, TimeUnit.SECONDS)
            val plan = checkNotNull(out.nativePlanResult)
            assertTrue(out.text, out.isError)
            assertEquals(1L, release.count)
            assertEquals(applied, out.text.contains("文字输入阶段已获系统确认"))
            assertEquals(applied, plan.message.orEmpty().contains("文字输入阶段已获系统确认"))
            assertFalse(out.text, out.text.contains("输入操作已获系统确认"))
            assertFalse(plan.steps.single().completed)
            assertNull(plan.screen)
            assertNull(plan.steps.single().resolved)
            assertFalse((out.text + plan.toJson()).contains("coffee"))
            assertFalse((out.text + plan.toJson()).contains("Search"))
            assertEquals(if (applied) 1 else 0, writes)
            assertEquals(0, submits)
        } finally {
            release.countDown()
            pool.shutdownNow()
        }
    }

    @Test fun stoppingWhileSubmitConsentIsOpenKeepsTheVerifiedTextPhase() =
        interruptCallerWaitingForSubmit(applied = true)

    @Test fun stoppingBeforeTheFirstWriteHasNoTextPhaseReceipt() =
        interruptCallerWaitingForSubmit(applied = false)

    @Test fun mismatchedPendingInputCannotPublishATextPhaseReceipt() {
        actual = original.copy(elementId = 2, isSearchField = false)
        val out = submit()
        assertTrue(out.isError)
        val receipt = out.text + out.nativePlanResult?.toJson()
        assertFalse(receipt, receipt.contains("文字输入阶段已获系统确认"))
        assertTrue(questions.isEmpty())
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun replacedOwnerCannotUseThePriorAnswer() {
        onConfirm = { tasks.endTask(); tasks.begin() }
        assertTrue(submit().isError)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun lateDenyListIsStillCheckedAfterTheCard() {
        onConfirm = { policies = policies.copy(denyPackages = listOf("example.app")) }
        val result = submit()
        assertTrue(result.isError)
        assertTrue(result.text, result.text.contains("可能已有部分效果"))
        assertEquals(1, questions.size)
        assertEquals(1, writes)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun aReceiptCannotMoveTheCardOrSubmitToAnotherApp() {
        actual = actual.copy(packageName = "other.app")
        assertTrue(submit().isError)
        assertEquals(0, questions.size)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun aReceiptCannotReplaceTheOriginalElementWithAComposer() {
        actual = actual.copy(elementId = 2, label = "Comment")
        assertTrue(submit().isError)
        assertEquals(0, questions.size)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun aNativeFailureAfterConfirmationIsNotRetried() {
        completion = { allowed -> assertTrue(allowed()); submits++; ActionResult(false, "uncertain submit") }
        assertTrue(submit().isError)
        assertEquals(1, writes)
        assertEquals(1, submits)
        assertEquals(1, closes)
    }

    @Test fun exceptionFromTheNativeContinuationStillReleases() {
        completion = { throw IllegalStateException("native failed") }
        assertTrue(submit().isError)
        assertEquals(1, writes)
        assertEquals(0, submits)
        assertEquals(1, closes)
    }

    @Test fun existingSecretTextUsesTheSameConfirmationMask() {
        actual = actual.copy(isSecretField = true)
        policies = policies.copy(unlocks = PhoneUnlocks(secretFields = true))
        assertFalse(submit().isError)
        assertEquals(1, questions.size)
        assertTrue(questions.single().sentence.contains(SafetyRules.MASK))
        assertFalse(questions.single().sentence.contains("coffee"))
        assertEquals(1, writes)
        assertEquals(1, submits)
        assertEquals(1, closes)
    }
}
