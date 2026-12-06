package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Either
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCandidate
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStepResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import java.io.File
import java.io.IOException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillScriptReplayTest {
    @get:Rule val tmp = TemporaryFolder()
    private val root get() = File(tmp.root, "rootfs")
    private val privateDir get() = File(tmp.root, "native")
    private val home get() = File(root, "root/.dsh")
    private var now = 1000L
    private var names = 0
    private val from = PhoneSkillOrigin("replay-test", 1)
    private val document = PhoneSkillDocument("phone-search", "Search", "Search products", "When searching",
        listOf("example.shop"), PhoneSkillDocument.englishHeadings.mapValues { "Search products." }, true)
    private val parameter = mapOf("parameter" to "query")
    private val search = mapOf("text" to "Search", "role" to "input")
    private fun script(optional: Boolean = false) = PhoneSkillScript.parse(mapOf(
        "version" to 1, "revision" to 1,
        "parameters" to listOf(mapOf("name" to "query", "label" to "Search")),
        "apps" to listOf(mapOf("package" to "example.shop", "version" to 7, "signature" to "original")),
        "steps" to listOf(
            mapOf("do" to "open", "app" to "example.shop", "expect" to mapOf("app" to "example.shop")),
            mapOf("do" to "tap", "on" to search, "expect" to mapOf("exists" to search)),
            mapOf("do" to "type", "on" to search, "text" to parameter,
                "expect" to mapOf("text_equals" to mapOf("on" to search, "text" to parameter))),
        ) + if (optional) listOf(mapOf("do" to "tap", "on" to mapOf("text" to "Later"), "optional" to true,
            "expect" to mapOf("gone" to mapOf("text" to "Later")))) else emptyList(),
    ))
    private val original = PhoneSkillScript.App("example.shop", 7, "original")
    private val updated = PhoneSkillScript.App("example.shop", 8, "original")
    private val reinstalled = PhoneSkillScript.App("example.shop", 7, "replacement")
    private val values = mapOf("query" to "PRIVATE_SEARCH")

    private fun store(): PhoneSkillStore {
        home.mkdirs()
        return PhoneSkillStore(root, privateDir, { it }, { it }) { now++ }
    }

    private fun install(store: PhoneSkillStore, value: Map<String, Any?>? = script().toMap()): PhoneSkillSaved {
        val doc = document.copy(name = "phone-search-" + ('a' + names++))
        return store.accept(store.putDraft(doc, from, script = value).id)
    }

    private fun record(name: String) = File(privateDir, "records/$name.json")
    private fun status(name: String) = store().get(name).status
    private fun blockStateMirror(name: String): File {
        val mirror = File(home, "skills/$name/.state.json")
        assertTrue(mirror.delete())
        assertTrue(mirror.mkdir())
        File(mirror, "obstacle").writeText("Prevent atomic publication.")
        return mirror
    }

    private class FakeRuntime(var result: PhonePlanResult) : PhoneSkillScriptReplay.Runtime {
        var calls = 0
        var reads = 0
        var clockMs = 0L
        var plan: PhonePlan? = null
        var afterActions: () -> Unit = {}
        override fun run(plan: PhonePlan): PhonePlanResult {
            calls++
            this.plan = plan
            // Test-owned schedule: one observation after each visited step, no wall clock.
            val visited = result.stoppedAt ?: plan.steps.size
            repeat(visited) { reads++; clockMs += 10L }
            afterActions()
            return result
        }
    }

    @Test fun metadataLookupDoesNotReloadOrRetargetThePreparedScript() {
        val s = store()
        val saved = install(s)
        val requested = mutableListOf<Set<String>>()
        val prepared = PhoneSkillScriptReplay(s).prepare(saved.document.name, values) { packages ->
            requested += packages
            s.accept(s.putDraft(saved.document, from, saved.targetSnapshot(),
                script = script().toMap() + ("revision" to 2)).id)
            listOf(updated)
        } as PhoneSkillScriptReplay.Preparation.Ready
        assertEquals(listOf(setOf("example.shop")), requested)
        assertEquals(saved.readFingerprint, prepared.readStamp.fingerprint)
        assertNotEquals(prepared.readStamp.fingerprint, s.get(saved.document.name).readFingerprint)
        val reply = prepared.settle(PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 2))
        assertTrue(reply.needsRelearn)
        assertTrue(reply.accountingUncertain)
        assertNull(reply.stateChange)
        assertEquals(0L, s.get(saved.document.name).status.uses)
    }

    @Test fun completePlanIsBoundDispatchedOnceAndPromotedOnDisk() {
        val s = store()
        val script = script()
        val saved = install(s, script.toMap())
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "Results"))
        val result = PhoneSkillScriptReplay(s)
            .replay(saved.document.name, values, runtime, listOf(original)) as PhoneSkillScriptReplay.Reply.Finished

        assertEquals(1, runtime.calls)
        assertEquals(3, runtime.reads)
        assertEquals(30L, runtime.clockMs)
        assertEquals("PRIVATE_SEARCH", (runtime.plan!!.steps[2].action as PlanAction.Type).text)
        assertEquals(script.steps, result.completed)
        assertNull(result.failed)
        assertTrue(result.remaining.isEmpty())
        assertFalse(result.completed.toString().contains("PRIVATE_SEARCH"))
        assertFalse(record(saved.document.name).readText().contains("PRIVATE_SEARCH"))
        val persisted = status(saved.document.name)
        assertEquals("active", persisted.state)
        assertEquals(1L, persisted.uses)
        assertEquals(listOf("ok"), persisted.recent)
        assertTrue(persisted.proven)
        assertFalse(result.accountingUncertain)
    }

    @Test fun prepareReturnsACorePlanWithoutAccountingAndTheSameReadySettlesOnce() {
        val s = store()
        val saved = install(s)
        val params = values.toMutableMap()
        val before = record(saved.document.name).readText()
        val prepared = PhoneSkillScriptReplay(s).prepare(saved.document.name, params) as
            PhoneSkillScriptReplay.Preparation.Ready
        assertEquals(before, record(saved.document.name).readText())
        params["query"] = "CHANGED_AFTER_PREPARATION"
        assertEquals("PRIVATE_SEARCH", (prepared.plan.steps[2].action as PlanAction.Type).text)

        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "Results"))
        val result = runtime.run(prepared.plan)
        val first = prepared.settle(result)
        assertSame(first, prepared.settle(result))
        assertEquals("promoted", first.stateChange?.change)
        assertEquals(saved.document.name, first.stateChange?.skill?.document?.name)
        assertSame(result, first.result)
        assertEquals(1, runtime.calls)
        assertEquals(1L, status(saved.document.name).uses)
        assertEquals(listOf("ok"), status(saved.document.name).recent)
    }

    @Test fun exactNativeResolverReturnsOnlyAPlanOrOneExplanationWithoutExecutingOrScoring() {
        val s = store()
        val saved = install(s)
        val before = record(saved.document.name).readText()
        val owner = (PhoneTasks().begin() as PhoneTasks.Begin.Go).owner
        val replay = PhoneSkillScriptReplay(s)
        val resolve: (String, Map<String, Any?>, PhoneTasks.Owner) -> Either<String, PhonePlan> = replay::resolvePlanSkill
        val ready = resolve(saved.document.name, values, owner) as Either.Right
        assertEquals("PRIVATE_SEARCH", (ready.value.steps[2].action as PlanAction.Type).text)
        assertEquals(before, record(saved.document.name).readText())
        for (params in listOf(emptyMap(), mapOf("query" to null), values + ("extra" to "PRIVATE_EXTRA"))) {
            val rejected = resolve(saved.document.name, params, owner) as Either.Left
            assertTrue(rejected.value.contains("未开始"))
            assertFalse(rejected.value.contains("PRIVATE_"))
            assertFalse(rejected.value.contains('\n'))
        }
        assertEquals(before, record(saved.document.name).readText())
        val legacy = install(s, null)
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.NO_SCRIPT.message,
            (resolve(legacy.document.name, emptyMap(), owner) as Either.Left).value)
        assertEquals(0L, status(legacy.document.name).uses)
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.NOT_FOUND.message,
            (resolve("phone-missing", values, owner) as Either.Left).value)
        s.setEnabled(saved.document.name, false)
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.SUSPENDED.message,
            (resolve(saved.document.name, values, owner) as Either.Left).value)
        assertEquals(0L, status(saved.document.name).uses)
    }

    @Test fun secondStepDeviationHandsBackVerifiedPrefixFailureRemainderAndScreen() {
        val s = store()
        val script = script()
        val saved = install(s, script.toMap())
        val stepResults = listOf(PlanStepResult(1, "open", actMs = 1),
            PlanStepResult(2, "tap", resolved = PlanSelector.Literal(text = "Search", role = "input"),
                waitedFor = WaitedFor.TIMEOUT))
        val candidates = listOf(PlanCandidate(10, "Search", "input"), PlanCandidate(11, "Search", "input"))
        val stopped = PhonePlanResult(PlanOutcome.AMBIGUOUS, stoppedAt = 2,
            screen = "Two Search inputs", steps = stepResults, candidates = candidates)
        val runtime = FakeRuntime(stopped)
        val result = PhoneSkillScriptReplay(s).replay(saved.document.name, values, runtime, listOf(original)) as
            PhoneSkillScriptReplay.Reply.Finished

        assertEquals(1, runtime.calls)
        assertEquals(2, runtime.reads)
        assertEquals(20L, runtime.clockMs)
        assertEquals(listOf(script.steps[0]), result.completed)
        assertEquals(script.steps[1], result.failed)
        assertEquals(listOf(script.steps[2]), result.remaining)
        assertSame(stopped, result.result)
        assertEquals("Two Search inputs", result.result.screen)
        assertEquals(stepResults, result.result.steps)
        assertEquals(candidates, result.result.candidates)
        assertEquals(listOf("miss"), status(saved.document.name).recent)
    }

    @Test fun missingParametersAndSuspensionNeverStartOrScore() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val replay = PhoneSkillScriptReplay(s)
        val before = record(name).readText()
        val missing = replay.replay(name, emptyMap<String, String>(), runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.MISSING_PARAMETERS, missing.reason)
        assertEquals(listOf("query"), missing.missing)
        assertEquals(before, record(name).readText())
        s.setEnabled(name, false)
        val suspended = record(name).readText()
        val disabled = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.SUSPENDED, disabled.reason)
        assertEquals(suspended, record(name).readText())
        assertEquals(0, runtime.calls)
        assertEquals(0, runtime.reads)
        assertEquals(0L, runtime.clockMs)
    }

    @Test fun unexpectedParametersAreRejectedWithoutDispatchOrScoring() {
        val s = store()
        val saved = install(s)
        val before = record(saved.document.name).readText()
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val result = PhoneSkillScriptReplay(s)
            .replay(saved.document.name, values + ("extra" to "PRIVATE_EXTRA"), runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.INVALID_PARAMETERS, result.reason)
        assertEquals(0, runtime.calls)
        assertFalse(result.toString().contains("PRIVATE_EXTRA"))
        assertEquals(before, record(saved.document.name).readText())
    }

    @Test fun parameterShapeAndCoreParserLimitsAreCheckedBeforeExecution() {
        val s = store()
        val saved = install(s)
        val before = record(saved.document.name).readText()
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val replay = PhoneSkillScriptReplay(s)
        val invalid: List<Map<*, *>> = listOf(
            mapOf("query" to "PRIVATE_SEARCH", 7 to "PRIVATE_EXTRA"),
            mapOf("query" to null),
            mapOf("query" to listOf("PRIVATE_SEARCH")),
            mapOf("query" to "x".repeat(2001)),
        )
        for (params in invalid) {
            val result = replay.replay(saved.document.name, params, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
            assertEquals(PhoneSkillScriptReplay.NotStartedReason.INVALID_PARAMETERS, result.reason)
            assertFalse(result.message.contains("PRIVATE_"))
            assertEquals(before, record(saved.document.name).readText())
        }
        assertEquals(0, runtime.calls)
    }

    @Test fun missingSkillReturnsAShortNotStartedExplanation() {
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val replay = PhoneSkillScriptReplay(store())
        for (name in listOf("phone-missing", "../PRIVATE_NAME")) {
            val result = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
            assertEquals(PhoneSkillScriptReplay.NotStartedReason.NOT_FOUND, result.reason)
            assertFalse(result.message.contains(name))
            assertTrue(result.message.contains("未开始"))
        }
        assertEquals(0, runtime.calls)
    }

    @Test fun oneBasedStopPositionsDoNotDependOnStepEvidenceOrAnAvailableScreen() {
        val s = store()
        val script = script()
        for (position in listOf(1, 3)) {
            val saved = install(s, script.toMap())
            val stopped = PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = position)
            val runtime = FakeRuntime(stopped)
            val result = PhoneSkillScriptReplay(s).replay(saved.document.name, values, runtime) as
                PhoneSkillScriptReplay.Reply.Finished
            assertSame(stopped, result.result)
            assertNull(result.result.screen)
            assertTrue(result.result.steps.isEmpty())
            assertEquals(script.steps.take(position - 1), result.completed)
            assertEquals(script.steps[position - 1], result.failed)
            assertEquals(script.steps.drop(position), result.remaining)
            assertEquals(1, runtime.calls)
        }
    }

    @Test fun finalReadRefusalHasNoInventedFailedInstructionAndScoresOnce() {
        val s = store()
        val saved = install(s)
        val ready = PhoneSkillScriptReplay(s).prepare(saved.document.name, values) as PhoneSkillScriptReplay.Preparation.Ready
        val result = PhonePlanResult(PlanOutcome.DENIED, steps = listOf("open", "tap", "type").mapIndexed { index, action ->
            PlanStepResult(index + 1, action)
        })
        val reply = ready.settle(result)
        assertEquals(script().steps, reply.completed)
        assertNull(reply.failed)
        assertTrue(reply.remaining.isEmpty())
        assertSame(reply, ready.settle(result))
        assertEquals(1L, status(saved.document.name).uses)
        assertEquals(listOf("void"), status(saved.document.name).recent)
    }

    @Test fun retiredOriginClosesTheExactReadyWithoutTouchingStorage() {
        val s = store()
        val saved = install(s)
        val ready = PhoneSkillScriptReplay(s).prepare(saved.document.name, values) as PhoneSkillScriptReplay.Preparation.Ready
        assertEquals(PhoneSkillReadStamp(saved.document.name, saved.readFingerprint), ready.readStamp)
        val before = record(saved.document.name).readText()
        ready.closeWithoutAccounting()
        ready.closeWithoutAccounting()
        assertThrows(IllegalStateException::class.java) { ready.settle(PhonePlanResult(PlanOutcome.DONE)) }
        assertEquals(before, record(saved.document.name).readText())
        assertEquals(0L, status(saved.document.name).uses)
    }

    @Test fun changedVersionOrSignatureDoesNotBlockAndDeviationPersistsRelearning() {
        val s = store()
        for (current in listOf(updated, reinstalled)) {
            val saved = install(s)
            val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "Results"))
            val replay = PhoneSkillScriptReplay(s)
            val done = replay.replay(saved.document.name, values, runtime, listOf(current)) as PhoneSkillScriptReplay.Reply.Finished
            assertFalse(done.needsRelearn)
            assertFalse(status(saved.document.name).needsRelearn)
            runtime.result = PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 2, screen = "Changed layout")
            val stopped = replay.replay(saved.document.name, values, runtime, listOf(current)) as PhoneSkillScriptReplay.Reply.Finished
            assertTrue(stopped.needsRelearn)
            val persisted = status(saved.document.name)
            assertTrue(persisted.needsRelearn)
            assertEquals(listOf("ok", "miss"), persisted.recent)
            assertEquals(2L, persisted.uses)
            assertEquals(2, runtime.calls)
        }
    }

    @Test fun cancellationDenialAndSensitivePagesReturnWithoutRetryOrFailureScore() {
        val s = store()
        for (stop in listOf(PlanOutcome.STOPPED, PlanOutcome.DENIED,
            PlanOutcome.SENSITIVE, PlanOutcome.TIMEOUT)) {
            val saved = install(s)
            val runtime = FakeRuntime(PhonePlanResult(stop, stoppedAt = 2, screen = "Hand back"))
            val result = PhoneSkillScriptReplay(s).replay(saved.document.name, values, runtime, listOf(updated)) as
                PhoneSkillScriptReplay.Reply.Finished
            assertEquals(1, runtime.calls)
            assertFalse(result.needsRelearn)
            assertEquals(1, result.completed.size)
            assertEquals(1, result.remaining.size)
            val persisted = status(saved.document.name)
            assertEquals(listOf("void"), persisted.recent)
            assertTrue(persisted.scored.isEmpty())
            assertFalse(persisted.needsRelearn)
        }
    }

    @Test fun skippedOptionalStepKeepsRuntimeEvidence() {
        val s = store()
        val saved = install(s, script(optional = true).toMap())
        val skipped = PlanStepResult(4, "tap", resolved = PlanSelector.Literal(text = "Later"), skipped = true)
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "Results", steps = listOf(skipped)))
        val result = PhoneSkillScriptReplay(s).replay(saved.document.name, values, runtime) as PhoneSkillScriptReplay.Reply.Finished
        assertEquals(1, runtime.calls)
        assertEquals(4, result.completed.size)
        assertEquals(listOf(skipped), result.result.steps)
        assertEquals(listOf("ok"), status(saved.document.name).recent)
    }

    @Test fun interruptedAccountingKeepsTheStoppedScreenAndDoesNotDoubleCountAfterRecovery() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val stopped = PhonePlanResult(PlanOutcome.EXPECT_FAILED, stoppedAt = 2, screen = "Actual page")
        val runtime = FakeRuntime(stopped)
        lateinit var blocked: File
        runtime.afterActions = { blocked = blockStateMirror(name) }
        val prepared = PhoneSkillScriptReplay(s).prepare(name, values) as PhoneSkillScriptReplay.Preparation.Ready
        val reply = prepared.settle(runtime.run(prepared.plan))
        assertSame(reply, prepared.settle(stopped))
        assertSame(stopped, reply.result)
        assertTrue(reply.accountingUncertain)
        assertEquals(1, runtime.calls)
        assertEquals(1, reply.completed.size)
        assertEquals(1, reply.remaining.size)
        assertTrue(blocked.deleteRecursively())
        val recovered = status(name)
        assertEquals(1L, recovered.uses)
        assertEquals(listOf("miss"), recovered.recent)
        assertEquals(recovered, status(name))
        assertEquals(1, runtime.calls)
    }

    @Test fun runtimeExceptionRecordsUncertaintyOnceAndPropagatesWithoutRetry() {
        val s = store()
        val saved = install(s)
        var calls = 0
        val failure = IllegalStateException("Runtime failed after dispatch")
        val replay = PhoneSkillScriptReplay(s)
        val runtime = PhoneSkillScriptReplay.Runtime { calls++; throw failure }
        try {
            replay.replay(saved.document.name, values, runtime)
            fail("Expected runtime failure")
        } catch (actual: IllegalStateException) { assertSame(failure, actual) }
        assertEquals(1, calls)
        val persisted = status(saved.document.name)
        assertEquals(1L, persisted.uses)
        assertEquals(listOf("void"), persisted.recent)
        assertTrue(persisted.scored.isEmpty())
    }

    @Test fun threeMissesSuspendFurtherReplayWhileVoidDoesNotAddAFailure() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 2, screen = "Missing"))
        val replay = PhoneSkillScriptReplay(s)
        replay.replay(name, values, runtime)
        for (stop in listOf(PlanOutcome.DENIED, PlanOutcome.TIMEOUT)) {
            runtime.result = PhonePlanResult(stop, stoppedAt = 2, screen = "No verdict")
            replay.replay(name, values, runtime)
        }
        assertEquals(listOf("miss"), status(name).scored)
        assertEquals("trial", status(name).state)
        runtime.result = PhonePlanResult(PlanOutcome.EXPECT_FAILED, stoppedAt = 2, screen = "Deviation")
        replay.replay(name, values, runtime)
        assertEquals("trial", status(name).state)
        assertEquals(listOf("miss", "miss"), status(name).scored)
        runtime.result = PhonePlanResult(PlanOutcome.AMBIGUOUS, stoppedAt = 2, screen = "Multiple targets")
        replay.replay(name, values, runtime)
        val suspended = status(name)
        assertEquals("suspended", suspended.state)
        assertEquals("misses", suspended.suspensionReason)
        assertEquals(listOf("miss", "miss", "miss"), suspended.scored)
        assertEquals(5L, suspended.uses)
        val before = record(name).readText()
        val blocked = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.SUSPENDED, blocked.reason)
        assertEquals(5, runtime.calls)
        assertEquals(before, record(name).readText())
    }

    @Test fun aNewScriptDuringExecutionCannotReceiveTheOldResultOrRelearnFlag() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val stopped = PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 2, screen = "Original run screen")
        val runtime = FakeRuntime(stopped)
        runtime.afterActions = {
            s.accept(s.putDraft(saved.document, from, saved.targetSnapshot(), script = script().toMap() + ("revision" to 2)).id)
        }
        val reply = PhoneSkillScriptReplay(s).replay(name, values, runtime, listOf(updated)) as PhoneSkillScriptReplay.Reply.Finished
        assertSame(stopped, reply.result)
        assertTrue(reply.needsRelearn)
        assertTrue(reply.accountingUncertain)
        assertEquals(1, runtime.calls)
        val replacement = store().get(name)
        assertEquals(2L, replacement.script!!["revision"])
        assertNotEquals(saved.readFingerprint, replacement.readFingerprint)
        assertEquals(0L, replacement.status.uses)
        assertTrue(replacement.status.recent.isEmpty())
        assertFalse(replacement.status.needsRelearn)
    }

    @Test fun editedInstructionsDuringExecutionDoNotReceiveTheOldResult() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val done = PhonePlanResult(PlanOutcome.DONE, screen = "Actual completed page")
        val runtime = FakeRuntime(done)
        runtime.afterActions = { s.save(name, sections = saved.document.sections + ("steps" to "Follow the revised instructions.")) }
        val replay = PhoneSkillScriptReplay(s)
        val reply = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Reply.Finished
        assertSame(done, reply.result)
        assertTrue(reply.accountingUncertain)
        val edited = store().get(name)
        assertNull(edited.script)
        assertNotEquals(saved.readFingerprint, edited.readFingerprint)
        assertEquals(0L, edited.status.uses)
        assertTrue(edited.status.recent.isEmpty())
        val fallback = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.NO_SCRIPT, fallback.reason)
        assertFalse(fallback.message.contains(edited.body))
        assertEquals(1, runtime.calls)
    }

    @Test fun disablingDuringExecutionKeepsTheExistingSuspension() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val done = PhonePlanResult(PlanOutcome.DONE, screen = "Completed before handoff")
        val runtime = FakeRuntime(done)
        runtime.afterActions = { s.setEnabled(name, false) }
        val replay = PhoneSkillScriptReplay(s)
        val reply = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Reply.Finished
        assertSame(done, reply.result)
        assertFalse(reply.accountingUncertain)
        val disabled = status(name)
        assertEquals("suspended", disabled.state)
        assertEquals("manual", disabled.suspensionReason)
        assertEquals(0L, disabled.uses)
        val next = replay.replay(name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.SUSPENDED, next.reason)
        assertEquals(1, runtime.calls)
    }

    @Test fun legacySkillsReturnAShortExplanationWithoutRunningAndSuspensionTakesPrecedence() {
        val s = store()
        val saved = install(s, null)
        val name = saved.document.name
        val before = record(name).readText()
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val replay = PhoneSkillScriptReplay(s)
        val fallback = replay.replay(name, emptyMap<String, String>(), runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.NO_SCRIPT, fallback.reason)
        assertFalse(fallback.message.contains(saved.body))
        assertEquals(before, record(name).readText())
        s.setEnabled(name, false)
        val disabled = replay.replay(name, emptyMap<String, String>(), runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.SUSPENDED, disabled.reason)
        assertEquals(0, runtime.calls)
        assertEquals(0L, status(name).uses)
    }

    @Test fun invalidStoredScriptsAreRejectedAtTheBoundaryWithoutRunningOrScoring() {
        val s = store()
        val saved = install(s, script().toMap() + ("version" to 2))
        val before = record(saved.document.name).readText()
        val runtime = FakeRuntime(PhonePlanResult(PlanOutcome.DONE, screen = "unused"))
        val result = PhoneSkillScriptReplay(s).replay(saved.document.name, values, runtime) as PhoneSkillScriptReplay.Preparation.NotStarted
        assertEquals(PhoneSkillScriptReplay.NotStartedReason.INVALID_SCRIPT, result.reason)
        assertEquals(0, runtime.calls)
        assertEquals(before, record(saved.document.name).readText())
    }

    @Test fun runtimeFailureKeepsItsIdentityWhenAccountingAlsoFails() {
        val s = store()
        val saved = install(s)
        val name = saved.document.name
        val failure = IOException("Dispatched action has an unknown result")
        var calls = 0
        lateinit var blocked: File
        val replay = PhoneSkillScriptReplay(s)
        val runtime = PhoneSkillScriptReplay.Runtime {
            calls++
            blocked = blockStateMirror(name)
            throw failure
        }
        try {
            replay.replay(name, values, runtime)
            fail("Expected the original runtime failure")
        } catch (actual: IOException) {
            assertSame(failure, actual)
            assertEquals(1, actual.suppressed.size)
        }
        assertEquals(1, calls)
        assertTrue(blocked.deleteRecursively())
        val recovered = status(name)
        assertEquals(1L, recovered.uses)
        assertEquals(listOf("void"), recovered.recent)
        assertTrue(recovered.scored.isEmpty())
    }
}
