package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Scroll
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import org.junit.Assert.*
import org.junit.Test

/** Existing device timeline, with real Core/Interpreter/formatter and an explicit dispatch refresh. */
class PhoneTargetMatchingBenchmarkTest {
    @Test fun collectionStopsBeforeUsingAnotherListAsAnUntilMatch() {
        fun page(vararg rows: Pair<Int, String>): DeviceFrame {
            val frame = DeviceFrame.DISPLAY
            val lists = rows.mapIndexed { index, (top, row) ->
                UiNode(ref = index + 1, className = "android.widget.ScrollView", desc = "Results", viewId = "results",
                    scrollable = true, scroll = Scroll.FORWARD, bounds = Box(0, top, 400, top + 300), children = listOf(
                        UiNode(text = row, bounds = Box(0, top + 10, 100, top + 40))))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null, frame,
                UiNode(bounds = frame, children = lists))))
        }
        val read = ModelStep("screen")
        val collect = ModelStep("collect", "可下滑", args = mapOf("max_pages" to 3, "until" to "B-only"))
        val scenario = BenchmarkScenario("repeated-list", page(20 to "A-first"), listOf(
            DeviceTransition("scroll", "results", page(20 to "A-second", 180 to "B-middle")),
            DeviceTransition("scroll", "results", page(180 to "B-only"))), listOf(read, collect))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val model = ScriptedPhoneModel()
            model.receive(fixture.core.call(read.tool, model.request(read)), read)
            val output = fixture.core.call(collect.tool, model.request(collect))
            assertFalse(output.text, output.isError)
            // A later public screen can truthfully show B. It must never supply a collected row or until match.
            val body = output.text.substringBefore("\n\n屏幕 ")
            assertEquals(listOf("1. A-first", "2. A-second"), body.lineSequence().filter { ". " in it }.toList())
            assertTrue(body, "读取 2 页" in body)
            assertFalse(body, "B-only" in body)
            assertEquals(2, fixture.driver.actions)
            fixture.driver.assertFinished()
        }
    }

    @Test fun aNumberedTargetCanMoveWithoutAnotherModelRead() {
        val result = PhoneTargetMatchingBenchmark.run("translated")
        assertFalse(result.output.text, result.output.isError)
        assertEquals(1, result.actions)
        assertEquals(Box(20, 40, 120, 80), result.targets.single().bounds)
        assertEquals(0, result.targetChangeRefusals)
        assertEquals(4, result.callReads)
    }

    @Test fun aReorderedRowDoesNotBorrowTheOldPosition() = refused("replaced")

    @Test fun identicalRowsMovingTogetherDoNotSelectAnArbitraryCopy() = refused("duplicates-moved")

    @Test fun aRemainingDuplicateCannotReplaceTheRowThatLeftTheScreen() = refused("duplicate-left-screen")

    @Test fun aDuplicateOmittedByTheTextBudgetCannotReplaceTheSelectedRow() = refused("hidden-duplicate-left-screen")

    @Test fun aMissingTargetReturnsTheNewScreenWithoutDispatch() = refused("missing")

    private fun refused(name: String) {
        val result = PhoneTargetMatchingBenchmark.run(name)
        assertTrue(result.output.text, result.output.isError)
        assertEquals(result.output.text, 0, result.actions)
        assertTrue(result.targets.toString(), result.targets.isEmpty())
        assertEquals(1, result.targetChangeRefusals)
        assertEquals(1, result.callReads)
        assertTrue(result.output.text, "屏幕 s2" in result.output.text)
    }

    @Test fun anExactTargetWinsBeforeTheOtherIdenticalRows() {
        val result = PhoneTargetMatchingBenchmark.run("exact-before-duplicates")
        assertFalse(result.output.text, result.output.isError)
        assertEquals(1, result.actions)
        assertEquals(Box(10, 20, 110, 60), result.targets.single().bounds)
        assertEquals(0, result.targetChangeRefusals)
    }

    @Test fun freshLiteralAmbiguityKeepsTheCandidatesAtBothDispatchChecks() {
        fun frame(duplicate: Boolean) = DeviceFrame(listOf(UiWindow(1, WindowKind.APP,
            DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY,
                children = (1..if (duplicate) 2 else 1).map { id -> UiNode(ref = id,
                    className = "android.widget.Button", text = "Continue", clickable = true,
                    viewId = "button_$id", bounds = Box(20, id * 80, 180, id * 80 + 40)) })) ))
        val results = listOf(6L, 11L).map { refreshMs ->
            val original = frame(false)
            val fresh = frame(true)
            val scenario = BenchmarkScenario("literal-ambiguous-$refreshMs", original, emptyList(), emptyList())
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
                // 6 ms reaches target(); 11 ms reaches perform() after the first fresh check.
                fixture.clock.schedule(refreshMs, accessibility = false) { fixture.driver.afterUser(fresh) }
                val readsBefore = fixture.driver.screenReads
                val output = fixture.core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap",
                    "on" to mapOf("text" to "Continue", "role" to "button")))))
                assertEquals(0, fixture.driver.actions)
                assertEquals(if (refreshMs == 6L) 2 else 3, fixture.driver.screenReads - readsBefore)
                checkNotNull(output.nativePlanResult)
            }
        }
        assertEquals(listOf(PlanOutcome.AMBIGUOUS, PlanOutcome.AMBIGUOUS), results.map { it.outcome })
        for (result in results) {
            assertEquals(listOf(1, 2), result.candidates.map { it.id })
            assertEquals(listOf("Continue", "Continue"), result.candidates.map { it.text })
            assertEquals(listOf("button", "button"), result.candidates.map { it.role })
            assertTrue(result.candidates.all { it.region?.contains("window=w1") == true })
            assertTrue(checkNotNull(result.screen).contains("[2]"))
        }
    }

    @Test fun partialDispatchWithNoVisibleOrdinalMatchRemainsAmbiguous() = partialOrdinal(0)

    @Test fun partialDispatchWithOneVisibleOrdinalMatchCannotAct() = partialOrdinal(1)

    @Test fun partialDispatchWithTwoVisibleOrdinalMatchesCannotAct() = partialOrdinal(2)

    private fun partialOrdinal(matches: Int) {
        for (budget in listOf(false, true)) for (refreshMs in listOf(6L, 11L)) {
            val original = literalFrame(2)
            val fresh = literalFrame(matches, partial = true, budget = budget)
            val transition = DeviceTransition("tap", "button_1", fresh, readyMs = 0,
                eventsMs = listOf(0), dispatchMs = 0)
            val scenario = BenchmarkScenario("partial-ordinal-$matches-$budget-$refreshMs", original,
                listOf(transition), emptyList())
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
                fixture.clock.schedule(refreshMs, accessibility = false) { fixture.driver.afterUser(fresh) }
                val readsBefore = fixture.driver.screenReads
                val output = fixture.core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap",
                    "on" to mapOf("text" to "Continue", "role" to "button", "index" to 0)))))
                assertEquals(output.text, 0, fixture.driver.actions)
                assertEquals(if (refreshMs == 6L) 2 else 3, fixture.driver.screenReads - readsBefore)
                val result = checkNotNull(output.nativePlanResult)
                assertEquals(output.text, PlanOutcome.AMBIGUOUS, result.outcome)
                assertEquals(matches, result.candidates.size)
                assertTrue(output.text, checkNotNull(result.screen).contains("屏幕 s3"))
                assertTrue(output.text, "不完整" in output.text)
            }
        }
    }

    @Test fun aUniqueLiteralWithoutAnOrdinalCanStillUseThePartialDispatchFrame() {
        for (budget in listOf(false, true)) {
            val original = literalFrame(1)
            val fresh = literalFrame(1, partial = true, budget = budget)
            val scenario = BenchmarkScenario("partial-unique-$budget", original, listOf(
                DeviceTransition("tap", "button_1", fresh, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)), emptyList())
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
                fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(fresh) }
                val output = fixture.core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap",
                    "on" to mapOf("text" to "Continue", "role" to "button")))))
                assertEquals(output.text, 1, fixture.driver.actions)
                assertEquals("button_1", fixture.driver.dispatchedTargets.single().viewId)
                assertEquals(PlanOutcome.STOPPED, output.nativePlanResult?.outcome)
                assertTrue(output.text, output.isError)
                assertTrue(checkNotNull(output.nativePlanResult).steps.single().completed)
                assertTrue(output.text, "尚不能确认计划完成" in output.text)
            }
        }
    }

    private fun literalFrame(matches: Int, partial: Boolean = false, budget: Boolean = false): DeviceFrame {
        val buttons = (1..matches).map { id -> UiNode(ref = id, className = "android.widget.Button",
            text = "Continue", clickable = true, viewId = "button_$id", bounds = Box(20, id * 40, 180, id * 40 + 30)) }
        val filler = if (budget) (1..80).map { id -> UiNode(ref = id + 10, className = "android.widget.Button",
            text = "Filler $id " + "x".repeat(60), clickable = true, viewId = "filler_$id",
            bounds = Box(20, 150 + id * 5, 180, 180 + id * 5)) } else emptyList()
        val windows = listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY,
            UiNode(bounds = DeviceFrame.DISPLAY, children = buttons + filler)))
        return DeviceFrame(if (partial && !budget) windows +
            UiWindow(2, WindowKind.APP, DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY, null) else windows)
    }

    @Test fun aLiteralTargetIsResolvedAgainOnTheActualDispatchFrame() {
        val result = PhoneTargetMatchingBenchmark.run("literal-refreshed")
        assertTrue(result.refreshedAtDispatch)
        assertFalse(result.output.text, result.output.isError)
        assertEquals(PlanOutcome.DONE, result.output.nativePlanResult?.outcome)
        assertEquals(1, result.actions)
        assertEquals("new-target", result.targets.single().viewId)
        assertEquals("new-target", result.output.nativePlanResult!!.steps.single().resolved!!.viewId)
        assertEquals(Box(20, 40, 120, 80), result.targets.single().bounds)
        assertEquals(0, result.targetChangeRefusals)
        assertEquals(5, result.callReads)
    }
}

/** Invoked explicitly for before/after counts; no Android, model service, or wall-clock measurement. */
internal object PhoneTargetMatchingBenchmark {
    val cases = listOf("translated", "replaced", "duplicates-moved", "duplicate-left-screen", "hidden-duplicate-left-screen", "missing", "exact-before-duplicates", "literal-refreshed")

    data class Result(val name: String, val output: ToolOutput, val actions: Int, val reads: Int,
                      val targetChangeRefusals: Int, val callReads: Int,
                      val targets: List<ScreenElement>, val refreshedAtDispatch: Boolean,
                      val waitMs: Long, val elapsedMs: Long) {
        fun report() = linkedMapOf<String, Any?>(
            "scenario" to name, "is_error" to output.isError,
            "outcome" to output.nativePlanResult?.outcome?.wire,
            "target_change_refusals" to targetChangeRefusals,
            "changed_word_in_public_result" to ("变了" in output.text),
            "core_call_capture_count" to callReads,
            "fixture_capture_count" to reads, "fixture_actions" to actions,
            "fixture_wait_ms" to waitMs, "fixture_elapsed_ms" to elapsedMs,
            "refreshed_at_dispatch" to refreshedAtDispatch,
            "dispatched_targets" to targets.map { linkedMapOf("view_id" to it.viewId,
                "bounds" to listOf(it.bounds.left, it.bounds.top, it.bounds.right, it.bounds.bottom)) },
            "public_output_utf16" to output.text.length,
            "public_output_utf8" to output.text.toByteArray(Charsets.UTF_8).size,
            "public_output" to output.text,
            "model_requests" to null, "device_elapsed_ms" to null,
        )
    }

    private val first = Box(10, 20, 110, 60)
    private val second = Box(10, 120, 110, 160)
    private val shifted = Box(20, 40, 120, 80)
    private val shiftedSecond = Box(20, 140, 120, 180)

    private fun button(ref: Int, label: String, viewId: String, bounds: Box) =
        UiNode(ref = ref, className = "android.widget.Button", text = label,
            clickable = true, viewId = viewId, bounds = bounds)

    private fun frame(vararg nodes: UiNode) = DeviceFrame(listOf(UiWindow(1, WindowKind.APP,
        DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY,
        UiNode(bounds = DeviceFrame.DISPLAY, children = nodes.toList()))))

    fun run(name: String): Result {
        require(name in cases)
        val duplicate = name == "duplicates-moved" || name == "duplicate-left-screen" || name == "exact-before-duplicates"
        val original = when {
            name == "hidden-duplicate-left-screen" -> frame(*(listOf(button(1, "Details", "target", first)) +
                (1..80).map { button(it + 1, "Filler row $it " + "x".repeat(60), "filler_$it", Box(10, 100 + it * 5, 110, 130 + it * 5)) } +
                button(82, "Details", "target", Box(10, 560, 110, 600))).toTypedArray())
            duplicate -> frame(button(1, "Details", "target", first), button(2, "Details", "target", second))
            name == "replaced" -> frame(button(1, "Continue", "target", first), button(2, "Cancel", "other", second))
            else -> frame(button(1, "Continue", "target", first))
        }
        val current = when (name) {
            "translated" -> frame(button(1, "Continue", "target", shifted))
            "replaced" -> frame(button(2, "Cancel", "other", first), button(1, "Continue", "target", second))
            "duplicates-moved" -> frame(button(1, "Details", "target", shifted), button(2, "Details", "target", shiftedSecond))
            "duplicate-left-screen", "hidden-duplicate-left-screen" -> frame(button(2, "Details", "target", shifted))
            "exact-before-duplicates" -> frame(button(1, "Details", "target", first), button(2, "Details", "target", shiftedSecond))
            "literal-refreshed" -> frame(button(3, "Continue", "new-target", shifted))
            else -> frame(button(2, "Cancel", "other", second))
        }
        val transition = DeviceTransition("tap", if (name == "literal-refreshed") "new-target" else "target",
            current, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)
        val scenario = BenchmarkScenario("target-$name", original, listOf(transition), emptyList())
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val initial = fixture.core.call("screen", mapOf("image" to false))
            check(!initial.isError)
            if (name == "hidden-duplicate-left-screen") {
                val shown = checkNotNull(fixture.driver.runtimeFrame("s1")).formatted
                check(shown.hidden > 0 && shown.elements.count { it.viewId == "target" } == 1)
            }
            var refreshedAtDispatch = false
            if (name == "literal-refreshed") {
                // The plan reads once, then target() reads once (5 ms each). Refresh only
                // during perform()'s separate capture, after the old target passed its gate.
                fixture.clock.schedule(11, accessibility = false) {
                    check(fixture.driver.actions == 0)
                    fixture.driver.afterUser(current)
                    refreshedAtDispatch = true
                }
            } else fixture.driver.afterUser(current)
            val readsBefore = fixture.driver.screenReads
            val output = if (name == "literal-refreshed") fixture.core.call("run",
                mapOf("steps" to listOf(mapOf("do" to "tap", "on" to mapOf("text" to "Continue", "role" to "button")))))
            else fixture.core.call("tap", mapOf("screen" to "s1", "id" to 1))
            return Result(name, output, fixture.driver.actions, fixture.driver.screenReads,
                fixture.driver.targetChangeRefusals, fixture.driver.screenReads - readsBefore,
                fixture.driver.dispatchedTargets.toList(), refreshedAtDispatch,
                fixture.clock.waitMs, fixture.clock.now - 1)
        }
    }

    @JvmStatic fun main(args: Array<String>) {
        require(args.isEmpty())
        println(Json.write(linkedMapOf("scope" to "existing synthetic device with real native runtime",
            "rows" to cases.map { run(it).report() })))
    }
}
