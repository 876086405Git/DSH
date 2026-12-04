package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import org.junit.Assert.*
import org.junit.Test

/** Real Core confirmations and literal dispatch, using the existing device clock and driver seam. */
class PhoneTargetAdmissionBenchmarkTest {
    private fun frame(text: String, id: String) = DeviceFrame(listOf(UiWindow(1, WindowKind.APP,
        DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(
            UiNode(ref = 1, className = "android.widget.Button", text = text, clickable = true,
                viewId = id, bounds = Box(20, 40, 120, 80)))))))
    private val literal = mapOf("steps" to listOf(mapOf("do" to "tap", "on" to mapOf("role" to "button"))))

    @Test fun anOrdinalStopsWhenEitherDispatchCaptureMissesAnApplicationWindow() = targetCoverageAtDispatch(indexed = true)

    @Test fun aUniqueLiteralStillActsWhenAnotherTargetWindowWasNotCaptured() = targetCoverageAtDispatch(indexed = false)

    private fun targetCoverageAtDispatch(indexed: Boolean) {
        val front = frame("Continue", "front")
        val back = frame("Other", "back").windows.single().let {
            UiWindow(2, WindowKind.APP, "another.app", it.title, it.bounds, it.root)
        }
        val complete = front.copy(windows = front.windows + back)
        val capturedFront = complete.copy(windows = front.windows, targetComplete = false)
        for (changeAfterMs in listOf(6L, 11L)) {
            val transitions = if (indexed) emptyList() else listOf(DeviceTransition("tap", "front", capturedFront,
                readyMs = 0, eventsMs = listOf(0), dispatchMs = 0))
            val scenario = BenchmarkScenario("literal-target-coverage", complete, transitions, emptyList())
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
                fixture.clock.schedule(changeAfterMs, accessibility = false) { fixture.driver.afterUser(capturedFront) }
                val selector = if (indexed) mapOf("role" to "button", "index" to 0) else mapOf("view_id" to "front")
                val readsBefore = fixture.driver.screenReads
                val output = fixture.core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap", "on" to selector))))
                assertEquals(output.text, indexed, output.isError)
                assertEquals(if (indexed) PlanOutcome.AMBIGUOUS else PlanOutcome.DONE, output.nativePlanResult!!.outcome)
                assertEquals(if (indexed) 0 else 1, fixture.driver.actions)
                if (indexed) {
                    assertTrue(output.text, output.text.contains("不完整"))
                    assertTrue(fixture.driver.dispatchedTargets.isEmpty())
                    assertEquals(if (changeAfterMs == 6L) 3 else 4, fixture.driver.screenReads)
                    assertEquals(if (changeAfterMs == 6L) 2 else 3, fixture.driver.screenReads - readsBefore)
                } else {
                    assertEquals("front", fixture.driver.dispatchedTargets.single().viewId)
                    assertEquals(5, fixture.driver.screenReads - readsBefore)
                }
                fixture.finish(2, output.text.length.toLong())
            }
        }
    }

    @Test fun aNewSensitiveTargetUsesItsOwnConfirmationAndCapturesAgainAfterWaiting() {
        val original = frame("Continue", "original")
        val sensitive = frame("删除", "delete")
        val final = frame("Continue later", "final")
        val scenario = BenchmarkScenario("literal-new-confirmation", original,
            listOf(DeviceTransition("tap", "final", final, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)), emptyList(),
            confirmationDelays = listOf(0, 25), confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK, Decision.ALLOW_ONCE))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(sensitive) }
            fixture.clock.schedule(20, accessibility = false) { fixture.driver.afterUser(final) }
            val readsBefore = fixture.driver.screenReads
            val output = fixture.core.call("run", literal)
            assertFalse(output.text, output.isError)
            assertEquals(6, fixture.driver.screenReads - readsBefore)
            assertEquals("final", fixture.driver.dispatchedTargets.single().viewId)
            assertEquals("final", output.nativePlanResult!!.steps.single().resolved!!.viewId)
            val measured = fixture.finish(2, output.text.length.toLong())
            assertEquals(2, measured.confirmations)
            assertEquals(1, measured.dispatches)
            assertTrue(measured.confirmationRequests.last().sentence.contains("删除"))
            assertEquals(25L, measured.userWaitMs)
        }
    }

    @Test fun aDifferentSensitiveReasonCannotBorrowTheEarlierOnceConfirmation() {
        val original = frame("删除", "delete")
        val current = frame("发送", "send")
        val scenario = BenchmarkScenario("literal-different-sensitive-reason", original,
            listOf(DeviceTransition("tap", "send", current, readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)), emptyList(),
            confirmationDecisions = listOf(Decision.ALLOW_ONCE, Decision.ALLOW_ONCE))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(current) }
            val output = fixture.core.call("run", literal)
            assertFalse(output.text, output.isError)
            assertEquals("send", fixture.driver.dispatchedTargets.single().viewId)
            assertEquals("send", output.nativePlanResult!!.steps.single().resolved!!.viewId)
            assertEquals(true, output.nativePlanResult!!.steps.single().targetSensitive)
            val trace = fixture.core.skillTrace.snapshot(checkNotNull(fixture.tasks.activeOwner()))!!
            assertEquals(io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneTaskTrace.Anchor.SEND, trace.steps.single().anchor)
            val measured = fixture.finish(2, output.text.length.toLong())
            assertEquals(2, measured.confirmations)
            assertTrue(measured.confirmationRequests.first().sentence.contains("删除"))
            assertTrue(measured.confirmationRequests.last().sentence.contains("发送"))
        }
    }

    @Test fun refusingTheActualTargetDoesNotDispatchOrClaimPartialEffects() {
        val original = frame("Continue", "original")
        val current = frame("删除", "delete")
        val scenario = BenchmarkScenario("literal-confirmation-denied", original, emptyList(), emptyList(),
            confirmationDecisions = listOf(Decision.ALLOW_APP_FOR_TASK, Decision.DENY))
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(current) }
            val output = fixture.core.call("run", literal)
            assertTrue(output.text, output.isError)
            assertEquals(PlanOutcome.DENIED, output.nativePlanResult!!.outcome)
            assertEquals(0, fixture.driver.actions)
            assertTrue(fixture.driver.dispatchedTargets.isEmpty())
            assertFalse(output.text, output.text.contains("可能已有部分效果"))
            assertTrue(output.text, output.text.contains("删除"))
            assertEquals(2, fixture.finish(2, output.text.length.toLong()).confirmations)
        }
    }
    @Test fun aScreenshotOnlyRestrictionKeepsTheMatchingReasonAndReadableScreen() = matchingRefusalVisibility(hidden = false)

    @Test fun hiddenAccessibilityContentDoesNotSupplyTheReplacementLabel() = matchingRefusalVisibility(hidden = true)

    @Test fun aFreshSecretHintRefusesTheTapWithTheExistingLock() = freshSecretHint(unlocked = false)

    @Test fun aFreshSecretHintStillAllowsTheTapWhenSecretFieldsAreUnlocked() = freshSecretHint(unlocked = true)

    private fun freshSecretHint(unlocked: Boolean) {
        fun input(hint: String) = DeviceFrame(listOf(UiWindow(1, WindowKind.APP,
            DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(
                UiNode(ref = 1, className = "android.widget.EditText", desc = "Account field", hint = hint,
                    editable = true, clickable = true, viewId = "account", bounds = Box(20, 40, 120, 80)))))))
        val before = input("Account")
        val fresh = input("密码")
        val oldElement = ScreenFormat.format(ScreenInput("s1", "Example", DeviceFrame.PACKAGE,
            400, 800, false, before.windows)).elements.single()
        val newElement = ScreenFormat.format(ScreenInput("s2", "Example", DeviceFrame.PACKAGE,
            400, 800, false, fresh.windows)).elements.single()
        assertEquals(oldElement.label, newElement.label)
        assertEquals(oldElement.viewId, newElement.viewId)
        assertEquals(oldElement.bounds, newElement.bounds)
        assertFalse(oldElement.secret)
        assertTrue(newElement.secret)
        val transitions = if (unlocked) listOf(DeviceTransition("tap", "account", fresh,
            readyMs = 0, eventsMs = listOf(0), dispatchMs = 0)) else emptyList()
        val scenario = BenchmarkScenario("literal-fresh-secret-hint", before, transitions, emptyList())
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val env = object : PhoneEnv by fixture.env {
                override fun policies() = PhonePolicies(autoDismissEnabled = false,
                    unlocks = PhoneUnlocks(secretFields = unlocked))
            }
            val core = PhoneCore(env, fixture.tasks, ActionLog(clock = { fixture.clock.now }), fixture.worker)
            assertFalse(core.call("screen", mapOf("image" to false)).isError)
            fixture.clock.schedule(11, accessibility = false) { fixture.driver.afterUser(fresh) }
            val readsBefore = fixture.driver.screenReads
            val output = core.call("run", mapOf("steps" to listOf(mapOf("do" to "tap",
                "on" to mapOf("view_id" to "account")))))
            assertEquals(output.text, !unlocked, output.isError)
            assertEquals(output.text, if (unlocked) PlanOutcome.DONE else PlanOutcome.SENSITIVE,
                output.nativePlanResult!!.outcome)
            assertEquals(if (unlocked) 1 else 0, fixture.driver.actions)
            assertEquals(if (unlocked) 5 else 3, fixture.driver.screenReads - readsBefore)
            if (unlocked) assertTrue(fixture.driver.dispatchedTargets.single().secret)
            else assertTrue(fixture.driver.dispatchedTargets.isEmpty())
            assertEquals(1, fixture.finish(2, output.text.length.toLong()).confirmations)
        }
    }

    private fun matchingRefusalVisibility(hidden: Boolean) {
        val replacement = "Replacement"
        val scenario = BenchmarkScenario("replacement-visibility", frame("Continue", "original"), emptyList(), emptyList())
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            assertFalse(fixture.core.call("screen", mapOf("image" to false)).isError)
            fixture.driver.afterUser(frame(replacement, "replacement").copy(secure = !hidden, hidden = hidden))
            val readsBefore = fixture.driver.screenReads
            val output = fixture.core.call("tap", mapOf("screen" to "s1", "id" to 1))
            assertTrue(output.text, output.isError)
            assertEquals(1, fixture.driver.targetChangeRefusals)
            assertEquals(2, fixture.driver.screenReads)
            assertEquals(1, fixture.driver.screenReads - readsBefore)
            assertEquals(0, fixture.driver.actions)
            assertEquals(output.text, if (hidden) PlanOutcome.SENSITIVE else PlanOutcome.NOT_FOUND,
                output.nativePlanResult!!.outcome)
            if (hidden) assertFalse(output.text, replacement in output.text)
            else assertTrue(output.text, output.text.startsWith("原位置现在是「$replacement」"))
        }
    }

    @Test fun aReplacementDiagnosticDoesNotPublishANewLabelAfterReadPermissionChanges() {
        val privateLabel = "PRIVATE_NEW_LABEL"
        val outputs = listOf(1L, 6L).map { changeAfterMs ->
            // The two captures are the Core target lookup and the final driver dispatch lookup.
            val scenario = BenchmarkScenario("replacement-read-revoked", frame("Continue", "original"), emptyList(), emptyList())
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                var policy = PhonePolicies(autoDismissEnabled = false)
                val env = object : PhoneEnv by fixture.env { override fun policies() = policy }
                val core = PhoneCore(env, fixture.tasks, ActionLog(clock = { fixture.clock.now }), fixture.worker)
                assertFalse(core.call("screen", mapOf("image" to false)).isError)
                fixture.clock.schedule(changeAfterMs, accessibility = false) {
                    fixture.driver.afterUser(frame(privateLabel, "replacement"))
                    policy = policy.copy(denyPackages = listOf(DeviceFrame.PACKAGE))
                }
                val output = core.call("tap", mapOf("screen" to "s1", "id" to 1))
                assertTrue(output.text, output.isError)
                assertEquals(output.text, 1, fixture.driver.targetChangeRefusals)
                assertEquals(0, fixture.driver.actions)
                assertTrue(fixture.driver.dispatchedTargets.isEmpty())
                output.text
            }
        }
        assertTrue(outputs.joinToString("\n"), outputs.none { privateLabel in it })
    }

}
