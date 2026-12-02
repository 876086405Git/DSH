package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.time.ZoneId
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

/** Real Core and interpreter outputs cross the trace and serialized storage boundaries. */
class PhoneTracePlanTest {
    private class Fixture(val counters: Boolean = true, val interruptAction: Boolean = false) : AutoCloseable {
        val time = AtomicLong(100)
        val tasks = PhoneTasks(time::get)
        val worker = SerialWorker("trace-plan-test", time::get) { false }
        val saved = mutableListOf<Map<String, Any?>>()
        val trace = PhoneTrace(time::get, saved::add)
        val driver = Driver()
        var confirms = 0

        inner class Driver : PhoneDriver {
            override val screen = PhoneScreen.MAIN
            var reads = 0
            var actions = 0
            var latest: RuntimeFrame? = null
            private val waiting = RuntimeDriverWait()
            override fun availability() = Availability(true)
            override fun foregroundPackage() = "example.app"
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                reads++
                time.addAndGet(2)
                val bounds = Box(0, 0, 400, 800)
                val button = UiNode(ref = 1, className = "android.widget.Button", text = "private target",
                    clickable = true, bounds = Box(0, 10, 300, 50))
                val root = UiNode(bounds = bounds, children = listOf(button))
                fun visits(node: UiNode): Long = 1 + node.children.sumOf(::visits)
                val count = visits(root)
                waiting.current()?.recordNodes(count)
                val id = "s$reads"
                val formatted = ScreenFormat.format(ScreenInput(id, "Example", "example.app", 400, 800, false,
                    listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds, root))))
                val snapshot = ScreenSnapshot(id, formatted.text, "Example", "example.app", readPackages = setOf("example.app"))
                latest = RuntimeFrame(snapshot, formatted, formatted.elements.map { it.observationKey }, true,
                    treeNodeVisits = count)
                return snapshot
            }
            override fun runtimeFrame(screenId: String) = latest?.takeIf { it.snapshot.id == screenId }
            override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> =
                if (!counters) RuntimeDriverResult(block()) else waiting.within(wait) {
                    waiting.current()!!.apply { recordEvents(0); recordNodes(0) }
                    block()
                }
            override fun target(screenId: String, elementId: Int): TargetInfo? {
                val element = runtimeFrame(screenId)?.formatted?.element(elementId) ?: return null
                return TargetInfo(screenId, element.id, element.role, element.label, "example.app", "Example",
                    element.password, element.secret, element.editable, element.viewId)
            }
            override fun perform(action: PhoneAction): ActionResult {
                actions++
                if (interruptAction) throw InterruptedException("private interrupted dispatch")
                time.addAndGet(5)
                val snapshot = observe(false, false)
                waiting.current()?.apply {
                    time.addAndGet(7)
                    recordEvents(2)
                    record(7, WaitedFor.STABLE)
                }
                return ActionResult(true, "private action detail", snapshot)
            }
            override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult = error("unused")
        }

        private val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies()
            override fun isLocked() = false
            override fun nowMs() = time.get()
            override fun driver(screen: PhoneScreen): PhoneDriver = driver
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { confirms++; return Decision.ALLOW_ONCE }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) {}
            }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unused"
            override fun zone(): ZoneId = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun system(): SystemApi = error("unused")
        }, tasks, ActionLog(), worker)

        fun call(tool: String, args: Map<String, Any?>): ToolOutput =
            trace.call(null, null, tool, time.get()) { core.call(tool, args) }

        fun reload(): Map<String, Any?> {
            var disk: String? = null
            assertTrue(PhoneTraceStore({ disk }, { disk = it; true }).append(saved.single()))
            return PhoneTraceStore({ disk }, { true }).all().single()
        }
        override fun close() = worker.shutdown()
    }

    private fun tap() = mapOf("do" to "tap", "on" to mapOf("text" to "private target"))
    @Suppress("UNCHECKED_CAST")
    private fun steps(record: Map<String, Any?>): List<Map<String, Any?>> =
        ((record["calls"] as List<Map<String, Any?>>).single()["steps"] as List<Map<String, Any?>>)

    @Test fun actualSingleToolInterpreterMetadataSurvivesReload() {
        Fixture().use { f ->
            val output = f.call("tap", mapOf("text" to "private target"))
            assertEquals(PlanOutcome.DONE, output.nativePlanResult!!.outcome)
            assertEquals(1, f.driver.actions)
            assertEquals(1, f.confirms)
            val step = steps(f.reload()).single()
            assertEquals(true, step["completed"])
            assertEquals(2L, step["wait_event_count"])
            assertEquals(4L, step["tree_node_visits"])
            assertEquals(7L, step["wait_ms"])
        }
    }

    @Test fun actualPlanKeepsPerStepCountsWithoutExportingPrivateMetadata() {
        Fixture().use { f ->
            val output = f.call("run", mapOf("steps" to listOf(tap(), tap())))
            assertEquals(PlanOutcome.DONE, output.nativePlanResult!!.outcome)
            assertEquals(2, f.driver.actions)
            val restored = f.reload()
            assertEquals(listOf(2L, 2L), steps(restored).map { it["wait_event_count"] })
            assertEquals(listOf(4L, 2L), steps(restored).map { it["tree_node_visits"] })
            assertEquals(listOf(true, true), steps(restored).map { it["completed"] })
            assertFalse(Json.write(restored).contains("private"))
            assertFalse(Json.write(restored).contains("example.app"))
            for (key in listOf("wait_event_count", "tree_node_visits", "waitEventCount", "treeNodeVisits")) {
                assertFalse(Json.write(McpServer.toolResult(output)).contains(key))
                assertFalse(Json.write(output.nativePlanResult!!.toJson()).contains(key))
            }
        }
    }

    @Test fun unsupportedDriverCountersStayUnknownDespiteACompletedStep() {
        Fixture(counters = false).use { f ->
            val output = f.call("tap", mapOf("text" to "private target"))
            assertEquals(PlanOutcome.DONE, output.nativePlanResult!!.outcome)
            val step = steps(f.reload()).single()
            assertEquals(true, step["completed"])
            for (key in listOf("wait_event_count", "tree_node_visits")) {
                assertTrue(step.containsKey(key))
                assertNull(step[key])
            }
        }
    }

    @Test fun interruptedDispatchDoesNotTurnKnownResolutionCountsIntoCompleteTotals() {
        Fixture(interruptAction = true).use { f ->
            val output = f.call("run", mapOf("steps" to listOf(tap())))
            assertEquals(PlanOutcome.STOPPED, output.nativePlanResult!!.outcome)
            assertEquals(1, f.driver.reads)
            assertEquals(1, f.driver.actions)
            val step = steps(f.reload()).single()
            assertEquals(false, step["completed"])
            assertEquals(2L, step["resolve_ms"])
            for (key in listOf("act_ms", "wait_ms", "wait_event_count", "tree_node_visits")) {
                assertTrue(step.containsKey(key))
                assertNull(step[key])
            }
        }
    }

    @Test fun readOnlyPlanPreservesKnownZeroWaitEvents() {
        Fixture().use { f ->
            val output = f.call("run", mapOf("steps" to listOf(mapOf("do" to "read"))))
            assertEquals(PlanOutcome.DONE, output.nativePlanResult!!.outcome)
            assertEquals(0, f.driver.actions)
            val step = steps(f.reload()).single()
            assertEquals(true, step["completed"])
            assertEquals(0L, step["wait_event_count"])
            assertEquals(2L, step["tree_node_visits"])
            assertEquals(0L, step["act_ms"])
            assertEquals(0L, step["wait_ms"])
        }
    }

    private fun decodeStep(step: Map<String, Any?>): Map<String, Any?> {
        var record: Map<String, Any?>? = null
        PhoneTrace({ 110L }, { record = it }).call(null, null, "run", 100) { ToolOutput("fixture") }
        val row = checkNotNull(record)
        @Suppress("UNCHECKED_CAST")
        val call = (row["calls"] as List<Map<String, Any?>>).single() + ("steps" to listOf(step))
        val disk = Json.write(mapOf("schema_version" to 1, "tasks" to listOf(row + ("calls" to listOf(call)))))
        return steps(PhoneTraceStore({ disk }, { true }).all().single()).single()
    }

    @Test fun legacyStepFieldsRemainAbsentWhileKnownFalseAndZeroRemainPresent() {
        val legacy = mapOf("index" to 0L, "resolve_ms" to 0L, "act_ms" to 0L, "wait_ms" to 0L, "waited_for" to "none")
        assertEquals(legacy, decodeStep(legacy))
        val partial = legacy + mapOf("completed" to false, "wait_event_count" to 0L, "tree_node_visits" to null)
        assertEquals(partial, decodeStep(partial + ("private_selector" to "private input")))
    }

    @Test fun malformedOptionalMetadataIsRejectedAtTheDiskBoundary() {
        for (key in listOf("wait_event_count", "tree_node_visits")) {
            for (invalid in listOf(-1L, 1.5, "1", true, emptyList<Any>())) {
                assertThrows(IllegalStateException::class.java) { decodeStep(mapOf("index" to 0L, key to invalid)) }
            }
        }
        for (invalid in listOf(null, 0L, "false", emptyList<Any>())) {
            assertThrows(IllegalStateException::class.java) { decodeStep(mapOf("index" to 0L, "completed" to invalid)) }
        }
    }
}
