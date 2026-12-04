package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

/** Observe the existing driver callbacks while real Core admission and receipt consumers run. */
class PhoneTargetReceiptBenchmarkTest {
    private fun frame(text: String, id: String, bounds: Box = Box(20, 40, 120, 80)) =
        DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY,
            UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(UiNode(ref = 1,
                className = "android.widget.Button", text = text, clickable = true, viewId = id, bounds = bounds))))))

    private data class Admission(val target: TargetInfo, val decision: DispatchTargetAdmission,
                                 val selector: PlanSelector.Literal?)

    private class Probe(fixture: PhoneBenchmarkFixture) {
        val admissions = mutableListOf<Admission>()
        val receipts = mutableListOf<TargetInfo>()
        private val driver = object : PhoneDriver by fixture.driver {
            override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> =
                fixture.driver.withRuntimeWait(wait.copy(
                    onDispatchTarget = wait.onDispatchTarget?.let { admit -> { actual ->
                        admit(actual).also { admissions += Admission(actual, it, wait.dispatchSelector) }
                    } },
                    onDispatchTargetObserved = wait.onDispatchTargetObserved?.let { observe -> { actual ->
                        receipts += actual
                        observe(actual)
                    } },
                ), block)
        }
        private val env = object : PhoneEnv by fixture.env {
            override fun driver(screen: PhoneScreen): PhoneDriver? = driver.takeIf { it.screen == screen }
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver? = driver(screen)
        }
        val core = PhoneCore(env, fixture.tasks, ActionLog(clock = { fixture.clock.now }), fixture.worker)
    }

    private fun literal() = mapOf("steps" to listOf(mapOf("do" to "tap", "on" to mapOf("role" to "button"))))

    private fun measure(fixture: PhoneBenchmarkFixture, probe: Probe, before: Int, output: ToolOutput): BenchmarkRow {
        val row = fixture.finish(2, output.text.length.toLong())
        println("targetReceipt case=${row.scenario} captures=${row.screenReads - before}/${row.screenReads}" +
            " actions=${row.dispatches} confirmations=${row.confirmations} userWait=${row.userWaitMs}" +
            " wait=${row.waitMs} elapsed=${row.elapsedMs} admissions=${probe.admissions.map { it.decision }}" +
            " receipts=${probe.receipts.map { it.viewId }}")
        return row
    }

    private fun assertCanonical(target: TargetInfo, text: String, id: String) {
        assertEquals(text, target.label)
        assertEquals(id, target.viewId)
        assertEquals(true, target.selectorRecordable)
        assertEquals(PlanSelector.Literal(text = text, viewId = id, role = "button"), target.selectorResolved)
        assertEquals(true, target.selectorResolvedRecordable)
        assertEquals(setOf(DeviceFrame.PACKAGE), target.selectorReadPackages)
    }

    @Test fun acceptedLiteralDispatchReportsItsSameCaptureCanonicalTarget() {
        val original = frame("Continue", "target", Box(10, 20, 110, 60))
        val fresh = frame("Continue", "new-target")
        val scenario = BenchmarkScenario("receipt-literal-refreshed", original, listOf(
            DeviceTransition("tap", "new-target", fresh, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)),
            emptyList(), confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val probe = Probe(fixture)
            assertFalse(probe.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(fresh) }
            val before = fixture.driver.screenReads
            val output = probe.core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap",
                "on" to mapOf("text" to "Continue", "role" to "button")))))
            val row = measure(fixture, probe, before, output)
            assertFalse(output.text, output.isError)
            assertEquals(5, row.screenReads - before)
            assertEquals(1, row.confirmations)
            assertEquals(1, row.dispatches)
            val step = checkNotNull(output.nativePlanResult).steps.single()
            assertEquals("new-target", step.resolved?.viewId)
            val accepted = probe.admissions.single()
            assertEquals(DispatchTargetAdmission.ALLOW, accepted.decision)
            assertCanonical(accepted.target, "Continue", "new-target")
            assertSame(accepted.target, probe.receipts.single())
            assertEquals(accepted.target.selectorResolved, step.resolved)
            assertTrue(step.targetRecordable)
            assertEquals(accepted.target.selectorReadPackages, step.resolvedReadPackages)
        }
    }

    @Test fun refusedDispatchDoesNotReportAnAcceptedTarget() {
        val original = frame("Continue", "original")
        val sensitive = frame("删除", "delete")
        val scenario = BenchmarkScenario("receipt-denied", original, emptyList(), emptyList(),
            confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK, Decision.DENY))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val probe = Probe(fixture)
            assertFalse(probe.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(sensitive) }
            val before = fixture.driver.screenReads
            val output = probe.core.call("run", literal())
            val row = measure(fixture, probe, before, output)
            assertEquals(PlanOutcome.DENIED, output.nativePlanResult?.outcome)
            assertEquals(3, row.screenReads - before)
            assertEquals(2, row.confirmations)
            assertEquals(0, row.dispatches)
            assertEquals(DispatchTargetAdmission.REFUSE, probe.admissions.single().decision)
            assertEquals("delete", probe.admissions.single().target.viewId)
            assertTrue(probe.receipts.isEmpty())
            assertTrue(fixture.driver.dispatchedTargets.isEmpty())
        }
    }

    @Test fun aRecheckedTargetReportsOnlyTheFinalAcceptedCapture() {
        val original = frame("Continue", "original")
        val sensitive = frame("删除", "delete")
        val final = frame("Continue later", "final")
        val scenario = BenchmarkScenario("receipt-rechecked", original, listOf(
            DeviceTransition("tap", "final", final, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)), emptyList(),
            confirmationDelays = listOf(0, 25),
            confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK, Decision.ALLOW_ONCE))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val probe = Probe(fixture)
            assertFalse(probe.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(sensitive) }
            fixture.clock.schedule(20, accessibility = false) { fixture.driver.afterUser(final) }
            val before = fixture.driver.screenReads
            val output = probe.core.call("run", literal())
            val row = measure(fixture, probe, before, output)
            assertFalse(output.text, output.isError)
            assertEquals(6, row.screenReads - before)
            assertEquals(2, row.confirmations)
            assertEquals(25L, row.userWaitMs)
            assertTrue(row.confirmationRequests.last().sentence.contains("删除"))
            assertEquals(1, row.dispatches)
            assertEquals(listOf(DispatchTargetAdmission.RECHECK, DispatchTargetAdmission.ALLOW),
                probe.admissions.map { it.decision })
            assertEquals(listOf("delete", "final"), probe.admissions.map { it.target.viewId })
            assertSame(probe.admissions.last().target, probe.receipts.single())
            assertCanonical(probe.receipts.single(), "Continue later", "final")
            val step = checkNotNull(output.nativePlanResult).steps.single()
            assertEquals(probe.receipts.single().selectorResolved, step.resolved)
            assertTrue(step.targetRecordable)
            assertEquals(probe.receipts.single().selectorReadPackages, step.resolvedReadPackages)
        }
    }

    @Test fun numberedDispatchDoesNotInventLiteralSelectionFacts() {
        val original = frame("Continue", "target", Box(10, 20, 110, 60))
        val moved = frame("Continue", "target")
        val scenario = BenchmarkScenario("receipt-numbered", original, listOf(
            DeviceTransition("tap", "target", moved, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)),
            emptyList(), confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val probe = Probe(fixture)
            assertFalse(probe.core.call("screen", mapOf("image" to false)).isError)
            fixture.driver.afterUser(moved)
            val before = fixture.driver.screenReads
            val output = probe.core.call("tap", mapOf("screen" to "s1", "id" to 1))
            val row = measure(fixture, probe, before, output)
            assertFalse(output.text, output.isError)
            assertEquals(4, row.screenReads - before)
            assertEquals(1, row.confirmations)
            assertEquals(1, row.dispatches)
            val accepted = probe.admissions.single()
            assertEquals(DispatchTargetAdmission.ALLOW, accepted.decision)
            assertNull(accepted.selector)
            assertSame(accepted.target, probe.receipts.single())
            assertNull(accepted.target.selectorRecordable)
            assertNull(accepted.target.selectorResolved)
            assertNull(accepted.target.selectorResolvedRecordable)
            assertTrue(accepted.target.selectorReadPackages.isEmpty())
        }
    }
}
