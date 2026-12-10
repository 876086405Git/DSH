package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

class PhoneTraceTest {
    private val time = AtomicLong(100)
    private val saved = mutableListOf<Map<String, Any?>>()
    private val trace = PhoneTrace(time::get, saved::add, "00000000-0000-0000-0000-000000000001")
    private val tasks = PhoneTasks(clock = time::get).also { task -> task.addListener { trace.state(task, it) } }
    private val caller = PhoneCaller("session", "run", "call", 1)
    private fun advance(ms: Long) { time.addAndGet(ms) }
    private fun begin(task: PhoneTasks = tasks): PhoneTasks.Owner {
        return (task.begin() as PhoneTasks.Begin.Go).owner.also(trace::bind)
    }
    @Suppress("UNCHECKED_CAST")
    private fun calls(task: Map<String, Any?> = saved.single()) = task["calls"] as List<Map<String, Any?>>

    @Test fun normalCallKeepsOnlyCountsAndPersistsWhenTaskEnds() {
        val output = ToolOutput("private screen text", image = byteArrayOf(1, 2), imageMime = "image/png")
        assertSame(output, trace.call(tasks, caller, "screen", time.get()) { begin(); advance(12); output })
        assertTrue(saved.isEmpty())
        advance(8)
        tasks.endTask()
        val task = saved.single()
        val call = calls().single()
        assertEquals(100L, task["start_ms"])
        assertEquals(120L, task["end_ms"])
        assertEquals(1L, task["task_id"])
        assertEquals(112L, call["end_ms"])
        assertEquals(0L, call["user_wait_ms"])
        assertEquals("success", call["outcome"])
        assertEquals(output.text.length, call["response_chars"])
        assertEquals(true, call["has_image"])
        assertFalse(Json.write(task).contains(output.text))
    }

    @Test fun confirmationUsesFakeClockAndPreservesTheOriginalDecision() {
        val delegate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision { advance(45); return Decision.DENY }
            override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.CONTINUE
            override fun status(text: String?) {}
        }
        val gate = PhoneTraceGate(trace, tasks, delegate)
        trace.call(tasks, caller, "tap", time.get()) {
            val owner = begin()
            advance(5)
            assertEquals(Decision.DENY, gate.confirm(ConfirmRequest("secret prompt", "secret app", "example.app", true, owner = owner)))
            advance(7)
            ToolOutput("secret refusal", isError = true)
        }
        tasks.endTask()
        assertEquals(45L, calls().single()["user_wait_ms"])
        assertEquals("denied", calls().single()["outcome"])
        assertEquals(45L, saved.single()["user_wait_ms"])
        assertFalse(Json.write(saved).contains("secret"))
    }

    @Test fun stoppingDuringACallFinishesAfterTheOriginalCallReturns() {
        trace.call(tasks, caller, "tap", time.get()) {
            begin()
            advance(9)
            tasks.stop("private reason")
            assertTrue(saved.isEmpty())
            advance(3)
            ToolOutput("stopped", isError = true)
        }
        assertEquals(112L, saved.single()["end_ms"])
        assertEquals("stopped", calls().single()["outcome"])
        assertEquals(1, saved.size)
        assertFalse(Json.write(saved).contains("private reason"))
    }

    @Test fun anUnansweredConfirmationKeepsTheDeniedTraceOutcome() {
        val delegate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision { advance(request.timeoutMs); return Decision.TIMEOUT }
            override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.CONTINUE
            override fun status(text: String?) {}
        }
        val gate = PhoneTraceGate(trace, tasks, delegate)
        trace.call(tasks, caller, "tap", time.get()) {
            val owner = begin()
            assertEquals(Decision.TIMEOUT, gate.confirm(ConfirmRequest("step", "Example", "example.app", false, owner = owner)))
            ToolOutput("unanswered", isError = true)
        }
        tasks.endTask()
        assertEquals(120_000L, calls().single()["user_wait_ms"])
        assertEquals("denied", calls().single()["outcome"])
    }

    @Test fun separateTaskObjectsCannotShareConfirmationTime() {
        val other = PhoneTasks(clock = time::get, idSource = { 2 }).also { task -> task.addListener { trace.state(task, it) } }
        trace.call(tasks, caller, "screen", time.get()) {
            begin()
            trace.call(other, caller.copy(sessionId = "other", callId = "other-call"), "screen", time.get()) {
                begin(other)
                trace.wait(tasks, "handoff") { advance(30) }
                ToolOutput("other screen")
            }
            ToolOutput("first screen")
        }
        tasks.endTask(); other.endTask()
        val a = saved.single { it["task_id"] == 1L }
        val b = saved.single { it["task_id"] == 2L }
        assertEquals(30L, calls(a).single()["user_wait_ms"])
        assertEquals(0L, calls(b).single()["user_wait_ms"])
        assertNotEquals(a["trace_id"], b["trace_id"])
    }

    @Test fun nestedUserWaitsAreCountedAsAUnion() {
        trace.call(tasks, caller, "handoff", time.get()) {
            begin()
            trace.wait(tasks, "handoff") {
                advance(10)
                trace.wait(tasks, "confirm") { advance(20) }
                advance(10)
            }
            ToolOutput("done")
        }
        tasks.endTask()
        assertEquals(40L, calls().single()["user_wait_ms"])
        assertEquals(40L, saved.single()["user_wait_ms"])
    }

    @Test fun rejectedAdmissionHasNoInventedNativeTask() {
        trace.call(null, caller, "private unknown tool", time.get()) { advance(2); ToolOutput("refused", true) }
        assertNull(saved.single()["task_id"])
        assertEquals("unknown", calls().single()["tool"])
        assertEquals("error", calls().single()["outcome"])
        assertFalse(Json.write(saved).contains("private unknown"))
    }

    @Test fun exceptionsKeepTheirOriginalIdentityAndDoNotSaveTheMessage() {
        val failure = IllegalStateException("private failure")
        try {
            trace.call(null, caller, "screen", time.get()) { advance(4); throw failure }
            fail("expected failure")
        } catch (actual: IllegalStateException) { assertSame(failure, actual) }
        assertEquals("error", calls().single()["outcome"])
        assertFalse(Json.write(saved).contains("private failure"))
    }

    @Test fun runtimeStepsUseNativeResultsWithoutLeakingTheirContent() {
        val output = ToolOutput("completed one step").apply {
            nativePlanResult = PhonePlanResult(PlanOutcome.DONE, screen = "secret screen", steps = listOf(
                PlanStepResult(1, "type", resolved = PlanSelector.Literal(text = "secret selector"),
                    textParameter = "text_1", resolveMs = 2, actMs = 3, waitMs = 15,
                    waitedFor = WaitedFor.EXPECT, output = "private collection"),
            ))
        }
        trace.call(null, caller, "run", time.get()) {
            advance(20)
            output
        }
        @Suppress("UNCHECKED_CAST") val steps = calls().single()["steps"] as List<Map<String, Any?>>
        assertEquals(mapOf("index" to 0, "resolve_ms" to 2L, "act_ms" to 3L, "wait_ms" to 15L,
            "waited_for" to "expect", "completed" to true, "wait_event_count" to null, "tree_node_visits" to null), steps.single())
        assertFalse(Json.write(saved).contains("secret"))
        assertFalse(Json.write(saved).contains("private"))
        val wire = Json.write(McpServer.toolResult(output))
        assertTrue(wire.contains(output.text))
        assertFalse(wire.contains("secret"))
        assertFalse(wire.contains("resolve_ms"))
    }

    @Test fun modelFacingJsonCannotInventStepCounters() {
        trace.call(null, caller, "run", time.get()) {
            ToolOutput("""{"steps":[{"resolve_ms":2,"act_ms":3,"wait_ms":15,"waited_for":"expect"}]}""")
        }
        assertEquals(emptyList<Any>(), calls().single()["steps"])
    }

    @Test fun nativePlanOutcomesClassifyShortRepliesWithoutReadingTheirText() {
        for (outcome in PlanOutcome.entries) {
            trace.call(null, caller, "run", time.get()) {
                ToolOutput("short reply").apply { nativePlanResult = PhonePlanResult(outcome) }
            }
            val expected = when (outcome) {
                PlanOutcome.DONE -> "success"
                PlanOutcome.DENIED -> "denied"
                PlanOutcome.STOPPED -> "stopped"
                else -> "error"
            }
            assertEquals(expected, calls(saved.last()).single()["outcome"])
        }
    }

    @Test fun manyNativePlansRespectTheTaskLimitAndPreserveNoWaitSteps() {
        val result = PhonePlanResult(PlanOutcome.DONE, steps = (1..30).map { PlanStepResult(it, "read") })
        repeat(67) {
            trace.call(tasks, caller, "run", time.get()) {
                begin(); advance(1)
                ToolOutput("completed").apply { nativePlanResult = result }
            }
        }
        tasks.endTask()
        assertEquals(PhoneTrace.MAX_STEPS_PER_TASK, calls().sumOf { (it["steps"] as List<*>).size })
        assertEquals(true, calls().last()["steps_truncated"])
        var disk: String? = null
        assertTrue(PhoneTraceStore({ disk }, { disk = it; true }).append(saved.single()))
        val reloaded = PhoneTraceStore({ disk }, { true }).all().single()
        @Suppress("UNCHECKED_CAST") val steps = calls(reloaded).first()["steps"] as List<Map<String, Any?>>
        assertEquals("none", steps.first()["waited_for"])
    }

    private fun countedPlan(count: Int, onStep: () -> Unit) = ToolOutput("plan").apply {
        nativePlanResult = PhonePlanResult(PlanOutcome.DONE, steps = object : AbstractList<PlanStepResult>() {
            override val size = count
            override fun get(index: Int): PlanStepResult {
                onStep()
                return PlanStepResult(index + 1, "read")
            }
        })
    }

    @Test fun stepProjectionUsesTheRemainingBudgetButCompletionStillChoosesTheWinner() {
        var visited = 0
        fun run(id: String, count: Int) = trace.call(tasks, caller.copy(callId = id), "run", time.get()) {
            begin()
            countedPlan(count) { visited++ }
        }
        repeat(66) { run("full-$it", 30) }
        trace.call(tasks, caller.copy(callId = "outer"), "run", time.get()) {
            begin()
            run("inner", 8)
            countedPlan(30) { visited++ }
        }
        run("no-budget", 30)
        run("empty", 0)
        tasks.endTask()

        val rows = calls().associateBy { it["call_id"] }
        fun size(id: String) = (rows.getValue(id)["steps"] as List<*>).size
        assertEquals(8, size("inner"))
        assertEquals(12, size("outer"))
        assertEquals(true, rows.getValue("outer")["steps_truncated"])
        assertEquals(0, size("no-budget"))
        assertEquals(true, rows.getValue("no-budget")["steps_truncated"])
        assertEquals(false, rows.getValue("empty")["steps_truncated"])
        assertTrue(visited <= 66 * 30 + 8 + 20)
    }

    @Test fun callLimitIsVisibleInsteadOfReportingPartialDataAsComplete() {
        repeat(PhoneTrace.MAX_CALLS) {
            trace.call(tasks, caller, "screen", time.get()) { begin(); advance(1); ToolOutput("screen") }
        }
        var visited = 0
        trace.call(tasks, caller, "run", time.get()) {
            begin()
            countedPlan(1) { visited++ }
        }
        tasks.endTask()
        assertEquals(0, visited)
        assertEquals(PhoneTrace.MAX_CALLS + 1L, saved.single()["call_count"])
        assertEquals(true, saved.single()["calls_truncated"])
        assertEquals(PhoneTrace.MAX_CALLS, calls().size)
    }

    @Test fun legacyIdleRolloverDoesNotJoinTwoTasks() {
        val legacy = PhoneTasks(clock = time::get, idleMs = 10).also { task -> task.addListener { trace.state(task, it) } }
        trace.call(legacy, null, "screen", time.get()) { begin(legacy); ToolOutput("one") }
        advance(11)
        trace.call(legacy, null, "screen", time.get()) { begin(legacy); ToolOutput("two") }
        legacy.endTask()
        assertEquals(listOf(1L, 2L), saved.map { it["task_id"] })
        assertEquals(listOf(1, 1), saved.map { calls(it).size })
    }

    @Test fun denialDoesNotSpreadToAnotherOverlappingCall() {
        trace.call(tasks, caller, "tap", time.get()) {
            begin()
            trace.wait(tasks, "confirm", { it == Decision.DENY }) {
                advance(10)
                Decision.DENY
            }
            // Its admission overlaps the previous user's wait, but this is a different invocation.
            trace.call(tasks, caller.copy(callId = "second"), "screen", 105) {
                trace.bind(checkNotNull(tasks.activeOwner()))
                advance(5)
                ToolOutput("screen")
            }
            ToolOutput("denied", true)
        }
        tasks.endTask()
        assertEquals("denied", calls().single { it["call_id"] == "call" }["outcome"])
        assertEquals("success", calls().single { it["call_id"] == "second" }["outcome"])
    }

    @Test fun idleRolloverBetweenCallEntryAndBeginUsesTheActualOwner() {
        val legacy = PhoneTasks(clock = time::get, idleMs = 10).also { task -> task.addListener { trace.state(task, it) } }
        trace.call(legacy, null, "screen", time.get()) { begin(legacy); ToolOutput("one") }
        advance(9)
        trace.call(legacy, null, "screen", time.get()) { advance(2); begin(legacy); ToolOutput("two") }
        legacy.endTask()
        assertEquals(listOf(1L, 2L), saved.map { it["task_id"] })
        assertEquals(listOf(1, 1), saved.map { calls(it).size })
    }

    @Test fun replayEnvelopeCountsOnceAndMeasuresTheFinalResponse() {
        trace.call(tasks, caller, "replay", time.get()) {
            trace.call(tasks, caller, "replay", time.get()) { begin(); advance(5); ToolOutput("inner") }
            advance(3)
            ToolOutput("final reply")
        }
        tasks.endTask()
        assertEquals(1L, saved.single()["call_count"])
        assertEquals("final reply".length, calls().single()["response_chars"])
        assertEquals(108L, calls().single()["end_ms"])
    }

    @Test fun delayedStateFromAnOldTaskCannotEndItsReplacement() {
        val legacy = PhoneTasks(time::get)
        var delayed: PhoneTasks.Snapshot? = null
        legacy.addListener { state ->
            if (state.id == 1L && state.active && state.paused) delayed = state else trace.state(legacy, state)
        }
        trace.call(legacy, null, "screen", time.get()) { begin(legacy); ToolOutput("one") }
        advance(10); legacy.setPaused(true)
        advance(10); legacy.endTask()
        advance(10)
        trace.call(legacy, null, "tap", time.get()) {
            begin(legacy)
            trace.state(legacy, checkNotNull(delayed))
            trace.wait(legacy, "confirm", { it == Decision.DENY }) { advance(5); Decision.DENY }
            ToolOutput("denied", true)
        }
        val current = trace.current().single { it["task_id"] == 2L }
        assertTrue(legacy.snapshot().active)
        assertEquals(false, current["completed"])
        assertEquals("denied", calls(current).single()["outcome"])
        assertEquals(5L, calls(current).single()["user_wait_ms"])
        legacy.endTask()
    }

    @Test fun pauseObservedBeforeBindingKeepsItsOriginalOpeningTime() {
        trace.call(tasks, caller, "screen", time.get()) {
            val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
            advance(10); tasks.setPaused(true)
            advance(5); trace.bind(owner)
            advance(85); tasks.setPaused(false)
            ToolOutput("screen")
        }
        tasks.endTask()
        assertEquals(90L, saved.single()["user_wait_ms"])
        assertEquals(90L, calls().single()["user_wait_ms"])
        assertEquals(false, saved.single()["waits_truncated"])
    }

    @Test fun reorderedPauseEvidenceIsUnknownInsteadOfAFalseZero() {
        val observed = PhoneTasks(time::get)
        var delayed: PhoneTasks.Snapshot? = null
        observed.addListener { state ->
            if (state.paused) delayed = state else trace.state(observed, state)
        }
        trace.call(observed, caller, "screen", time.get()) {
            begin(observed)
            advance(10); observed.setPaused(true)
            advance(10); observed.setPaused(false)
            advance(10); trace.state(observed, checkNotNull(delayed))
            ToolOutput("screen")
        }
        observed.endTask()
        assertEquals(true, saved.single()["waits_truncated"])
        assertNull(saved.single()["user_wait_ms"])
        assertNull(calls().single()["user_wait_ms"])
    }

    @Test fun latePauseEvidenceInvalidatesAlreadyRecordedCallWaits() {
        val observed = PhoneTasks(time::get)
        var delayed: PhoneTasks.Snapshot? = null
        observed.addListener { state ->
            if (state.paused) delayed = state else trace.state(observed, state)
        }
        trace.call(observed, caller, "screen", time.get()) {
            begin(observed)
            advance(10); observed.setPaused(true)
            advance(10); observed.setPaused(false)
            advance(10)
            ToolOutput("screen")
        }
        val beforeLate = trace.current().single()
        advance(5); trace.state(observed, checkNotNull(delayed))
        val afterLate = trace.current().single()
        advance(5); observed.endTask()
        var disk: String? = null
        assertTrue(PhoneTraceStore({ disk }, { disk = it; true }).append(saved.single()))
        val reloaded = PhoneTraceStore({ disk }, { true }).all().single()
        assertEquals(false, beforeLate["waits_truncated"])
        assertEquals(0L, calls(beforeLate).single()["user_wait_ms"])
        for (record in listOf(afterLate, saved.single(), reloaded)) {
            assertEquals(true, record["waits_truncated"])
            assertNull(record["user_wait_ms"])
            val call = calls(record).single()
            assertEquals(100L, call["start_ms"])
            assertEquals(130L, call["end_ms"])
            assertEquals("success", call["outcome"])
            assertNull("late uncertainty must reach an already recorded call", call["user_wait_ms"])
        }
    }

    @Test fun stoppingBeforeBindingClosesTheObservedPause() {
        trace.call(tasks, caller, "screen", time.get()) {
            val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
            advance(10); tasks.setPaused(true)
            advance(10); tasks.stop("stopped")
            advance(5); trace.bind(owner)
            advance(75)
            ToolOutput("stopped", true)
        }
        assertEquals(10L, saved.single()["user_wait_ms"])
        assertEquals(10L, calls().single()["user_wait_ms"])
        assertEquals(false, saved.single()["waits_truncated"])
        assertEquals("stopped", calls().single()["outcome"])
    }

    @Test fun stopBeforeBindingRemainsStoppedAfterItsHoldExpires() {
        trace.call(tasks, caller, "screen", time.get()) {
            val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
            advance(10); tasks.setPaused(true)
            advance(10); tasks.stop("stopped")
            advance(5); trace.bind(owner)
            advance(tasks.stopHoldMs + 1)
            ToolOutput("stopped", true)
        }
        assertFalse(tasks.snapshot().stopped)
        assertEquals(10L, saved.single()["user_wait_ms"])
        assertEquals("stopped", calls().single()["outcome"])
    }
}
