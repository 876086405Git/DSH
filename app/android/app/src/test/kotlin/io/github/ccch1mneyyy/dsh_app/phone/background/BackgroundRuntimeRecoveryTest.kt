package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundRuntimeRecoveryTest {
    private fun frame(label: String, id: String = "b1"): RuntimeFrame {
        val element = Element(1, "按钮", label, Region.MIDDLE)
        return BackgroundRuntime.frame(ScreenSnapshot(id, "screen $id: $label", "Example", "example.app"),
            listOf(BackgroundRuntime.Fact(element, true, false, false)), true, 0, true, false)
    }

    private data class Read(val frame: RuntimeFrame? = null, val ok: Boolean = false, val code: String? = "frameNotReady")

    /** Actual interpreter/scope/waiter; only the transport replies and monotonic clock are scripted. */
    private class Host(var current: RuntimeFrame, replies: List<Read> = emptyList(), val repeat: Read? = null) : RuntimeHost {
        val queued = ArrayDeque(replies)
        val scopes = RuntimeDriverWait()
        var time = 0L
        var observations = 0
        var reads = 0
        var invalidations = 0
        var acknowledgements = 0
        var conditionChecks = 0
        var cancelAt: Long? = null
        val actions = mutableListOf<PlanAction>()
        override fun nowMs() = time
        override fun check(): RuntimeStop? = null
        override fun observe(): RuntimeDispatch { observations++; return RuntimeDispatch(frame = current) }
        override fun reference(screenId: String) = current.takeIf { it.snapshot.id == screenId }
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch = error("action-only fixture")
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            wait.onBeforeDispatch?.invoke(current)
            actions += action
            acknowledgements++
            val receipt = ActionResult(true, "action acknowledged")
            val result = scopes.within(wait) {
                val scope = scopes.current()!!
                val before = current
                val polled = BackgroundRuntime.poll(current, BackgroundRuntime.postReadLimit(scope, 3_000), wait.remainingMs, { time },
                    sleep = { time += it }, cancelled = { cancelAt?.let { time >= it } == true }, read = {
                        reads++
                        val reply = if (queued.isNotEmpty()) queued.removeFirst() else repeat ?: Read(current, true, null)
                        BackgroundRuntime.observation(reply, reply.ok, reply.code, wait.condition != null) {
                            if (!reply.ok) {
                                invalidations++
                                throw IllegalStateException(Reasons.of(reply.code))
                            }
                        }?.frame
                    }, condition = wait.condition?.let { expected -> { observed -> conditionChecks++; expected(observed) } },
                    same = BackgroundRuntime::same, changed = { BackgroundRuntime.changed(before, it) })
                scope.record(polled.waitMs, polled.waitedFor, polled.candidates)
                polled.value?.let { current = it }
                receipt.copy(screen = polled.value?.snapshot)
            }
            return RuntimeDispatch(frame = current.takeIf { result.value.screen != null }, message = result.value.message,
                waitMs = result.waitMs, waitedFor = result.waitedFor, candidates = result.candidates)
        }
    }

    private fun run(host: Host, expect: PlanCondition? = null, timeout: Long? = null, budget: Long = 10_000) = try {
        PhoneInterpreter(host).run(PhonePlan(listOf(
            PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Start")), expect, timeoutMs = timeout),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)),
        ), screen = io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen.BACKGROUND), { budget - host.time })
    } finally { Thread.interrupted() }

    @Test fun aPendingPostActionReadKeepsTheAcknowledgementAndRechecksOnlyANewFrame() {
        for (condition in listOf(PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), PlanCondition.Changed)) {
            val host = Host(frame("Start"), listOf(Read(), Read(frame("Continue", "b2"), true, null)))
            val result = run(host, condition, timeout = 1_000)
            println("pending_then_ready outcome=${result.outcome} wait=${host.time} reads=${host.reads} ack=${host.acknowledgements} invalidations=${host.invalidations}")
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(2, host.acknowledgements)
            assertEquals(2, host.actions.size)
            assertEquals(3, host.reads) // Pending, ready, then the next action's unchanged confirmation.
            assertEquals(0, host.invalidations)
            assertEquals(2, host.conditionChecks) // Initial reply and ready frame, never a missing sample.
            assertEquals(500L, result.steps.first().waitMs)
            assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
            assertTrue(result.steps.first().completed)
            assertEquals(750L, host.time)
        }
    }

    @Test fun anUnconditionalStepDoesNotBorrowItsConditionOnlyTimeout() {
        val actual = mutableListOf<PlanOutcome>()
        for (timeout in listOf(1L, 100L, 200L, 250L)) {
            val host = Host(frame("Start"))
            val result = run(host, timeout = timeout)
            println("unconditional timeout=$timeout outcome=${result.outcome} wait=${host.time} reads=${host.reads} ack=${host.acknowledgements}")
            actual += result.outcome
            if (result.outcome == PlanOutcome.DONE) {
                assertEquals(2, host.acknowledgements)
                assertEquals(2, host.reads)
                assertEquals(250L, result.steps.first().waitMs)
                assertEquals(WaitedFor.STABLE, result.steps.first().waitedFor)
                assertEquals(500L, host.time)
            }
        }
        assertEquals(List(4) { PlanOutcome.DONE }, actual)
    }

    @Test fun pendingSamplesCannotProveAbsenceOrResetTheConditionDeadline() {
        val host = Host(frame("Start"), repeat = Read())
        val result = run(host, PlanCondition.Gone(PlanSelector.Literal(text = "Start")), timeout = 600)
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, host.acknowledgements)
        assertEquals(2, host.reads)
        assertEquals(0, host.invalidations)
        assertEquals(1, host.conditionChecks)
        assertEquals(600L, host.time)
        assertEquals(600L, result.steps.single().waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.steps.single().waitedFor)
        assertEquals("Start", host.current.formatted.elements.single().label)
        assertTrue(result.steps.single().completed)
    }

    @Test fun permanentFailuresStillInvalidateAndStopWithoutAnotherReadOrAction() {
        for (code in listOf("treeUnavailable", "deviceUnavailable", "cancelled", "secureWindow", "unknownFailure")) {
            val host = Host(frame("Start"), repeat = Read(code = code))
            val result = run(host, PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), timeout = 1_000)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(1, host.acknowledgements)
            assertEquals(1, host.reads)
            assertEquals(1, host.invalidations)
            assertEquals(250L, host.time)
        }
    }

    @Test fun cancellationAndOverallBudgetExpiryWinBeforeAnotherObservation() {
        val cancelled = Host(frame("Start"), repeat = Read()).apply { cancelAt = 200 }
        assertEquals(PlanOutcome.STOPPED, run(cancelled, PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), timeout = 1_000).outcome)
        assertEquals(1, cancelled.acknowledgements)
        assertEquals(0, cancelled.reads)
        assertEquals(250L, cancelled.time)
        val expired = Host(frame("Start"))
        assertEquals(PlanOutcome.TIMEOUT, run(expired, timeout = 1, budget = 100).outcome)
        assertEquals(1, expired.acknowledgements)
        assertEquals(0, expired.reads)
        assertEquals(100L, expired.time)
    }

    @Test fun onlyExplicitPendingObservationMayBypassTheOriginalValidation() {
        var validations = 0
        assertNull(BackgroundRuntime.observation("ignored", false, "frameNotReady", true) { error("must not invalidate a pending private sample") })
        assertEquals("valid", BackgroundRuntime.observation("valid", true, "frameNotReady", true) { validations++ })
        assertEquals(1, validations)
        assertThrows(IllegalStateException::class.java) {
            BackgroundRuntime.observation("ignored", false, "frameNotReady", false) { throw IllegalStateException("strict observation") }
        }
    }

    @Test fun repeatedConditionalPhasesStillShareTheExistingStepBudget() {
        val scopes = RuntimeDriverWait()
        scopes.within(RuntimeWait({ 10_000 }, timeoutMs = 600, condition = { ConditionCheck.Pending })) {
            val scope = scopes.current()!!
            assertEquals(600L, BackgroundRuntime.postReadLimit(scope, 3_000))
            scope.record(400, WaitedFor.TIMEOUT)
            assertEquals(200L, BackgroundRuntime.postReadLimit(scope, 3_000))
            scope.record(200, WaitedFor.TIMEOUT)
            assertEquals(0L, BackgroundRuntime.postReadLimit(scope, 3_000))
        }
    }

    @Test fun aDefaultConditionCanObserveTheFirstReadyFrameAfterThreeSeconds() {
        val host = Host(frame("Start"), List(15) { Read() } + Read(frame("Continue", "b2"), true, null))
        val result = run(host, PlanCondition.Exists(PlanSelector.Literal(text = "Continue")))
        println("R2_BG default_ready outcome=${result.outcome} wait=${host.time} reads=${host.reads} ack=${host.acknowledgements}")
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(4_000L, result.steps.first().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
        assertEquals(2, host.acknowledgements)
        assertEquals(17, host.reads)
        assertEquals(4_250L, host.time)
    }

    @Test fun aPendingDefaultConditionStopsAtEightSeconds() {
        val host = Host(frame("Start"), repeat = Read())
        val result = run(host, PlanCondition.Exists(PlanSelector.Literal(text = "Continue")))
        println("R2_BG default_pending outcome=${result.outcome} wait=${host.time} reads=${host.reads} ack=${host.acknowledgements}")
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(8_000L, result.steps.single().waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.steps.single().waitedFor)
        assertEquals(1, host.acknowledgements)
        assertEquals(31, host.reads)
        assertEquals(8_000L, host.time)
    }

    @Test fun anExplicitConditionTimeoutCanStillExceedTheDefaultWindow() {
        val host = Host(frame("Start"), List(35) { Read() } + Read(frame("Continue", "b2"), true, null))
        val result = run(host, PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), timeout = 10_000, budget = 15_000)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(9_000L, result.steps.first().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
        assertEquals(2, host.acknowledgements)
        assertEquals(37, host.reads)
        assertEquals(9_250L, host.time)
    }

    @Test fun aMetDefaultConditionReturnsImmediatelyAndAParentDeadlineRemainsBinding() {
        val ready = Host(frame("Start"))
        val result = run(ready, PlanCondition.Exists(PlanSelector.Literal(text = "Start")))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(0L, result.steps.first().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
        assertEquals(1, ready.reads) // Only the following unconditional action settles.
        assertEquals(250L, ready.time)
        val expired = Host(frame("Start"), repeat = Read())
        assertEquals(PlanOutcome.TIMEOUT, run(expired,
            PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), budget = 2_500).outcome)
        assertEquals(2_500L, expired.time)
        assertEquals(9, expired.reads)
        assertEquals(1, expired.acknowledgements)
    }
}
