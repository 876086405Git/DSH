package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import android.os.SystemClock
import android.test.AndroidTestCase
import io.github.ccch1mneyyy.dsh_app.phone.A11yState
import io.github.ccch1mneyyy.dsh_app.phone.ActionLog
import io.github.ccch1mneyyy.dsh_app.phone.CollectRejection
import io.github.ccch1mneyyy.dsh_app.phone.ConfirmRequest
import io.github.ccch1mneyyy.dsh_app.phone.Decision
import io.github.ccch1mneyyy.dsh_app.phone.HandoffResult
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.PhoneCore
import io.github.ccch1mneyyy.dsh_app.phone.PhoneEnv
import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTaskObservations
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.UserGate
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import java.time.ZoneId
import junit.framework.Assert.*

/** Real Android Bundles and host driver/IO/envelopes; controlled peer replies, no physical input. */
@Suppress("DEPRECATION")
class BackgroundDisplayDeadlineTest : AndroidTestCase() {
    fun testHostCollectionReadsTheSelectedListButCannotPageIt() {
        val installed = "${SafetyRules.OWN_PACKAGE}.side"
        for (pkg in listOf(SafetyRules.OWN_PACKAGE, installed)) {
            val f = Fixture(packageName = pkg, installedPackage = installed)
            try {
                val initial = f.openList("named")
                val listReply = f.respond
                f.respond = { request -> listReply(request).apply {
                    putInt(Proto.COUNT, 4)
                    putStringArray(Proto.A_ROLE, arrayOf("列表", "文本", "文本", "文本"))
                    val labels = arrayOf("named", "left", "nested", "outside")
                    putStringArray(Proto.A_LABEL, labels)
                    val bounds = IntArray(16) { if (it % 4 < 2) 0 else 100 }
                    putIntArray(Proto.A_BOUNDS, bounds)
                    putIntArray(Proto.A_NATIVE_BOUNDS, bounds)
                    putIntArray(Proto.A_WINDOW_ID, IntArray(4) { 1 })
                    putIntArray(Proto.A_CHECKED, IntArray(4) { -1 })
                    putIntArray(Proto.A_MATCH_COUNT, IntArray(4) { 1 })
                    putStringArray(Proto.A_CLASS_NAME, Array(4) { if (it == 0) "android.widget.ListView" else "android.widget.TextView" })
                    putStringArray(Proto.A_LABEL_HASH, Array(4) { BackgroundTree.labelHash(labels[it], "", false, false, false) })
                    putIntArray(Proto.A_INDENT, intArrayOf(0, 1, 2, 0))
                    putIntArray(Proto.A_FLAGS, intArrayOf(Proto.FLAG_SCROLLABLE, 0, 0, 0))
                } }
                val named = f.display.collect(initial, 1, 1, "nested")
                assertEquals(named.stopReason, listOf("left", "nested"), named.items)
                assertEquals(setOf(pkg), named.readPackages)
                assertEquals(1, named.pages)
                assertEquals("untilMatched", named.stopReason)
                assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
                val other = f.openList("named")
                val local = f.display.collect(other, 1, 2, null)
                assertEquals(listOf("named"), local.items)
                assertEquals(1, local.pages)
                assertEquals(SafetyRules.OWN_APP_NO_PAGING, local.stopReason)
                assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
                val deniedId = f.openList("named")
                val denied = f.display.collect(deniedId, 1, 1, null, { true }, { false })
                assertEquals(0, denied.pages)
                assertTrue(denied.items.isEmpty())
                assertTrue(f.operations().isEmpty())
            } finally { f.close() }
        }
    }

    fun testOpenCapturesTheAbsoluteDeadlineBeforeEnteringItsIoThread() {
        val f = Fixture()
        try {
            val result = f.withDeadline { f.display.open(f.target) }
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_PROBE, Proto.OP_LAUNCH), f.operations())
            assertFalse(f.requests[0].containsKey(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertEquals(DEADLINE, f.requests[1].get(Proto.ACTION_DEADLINE_ELAPSED_MS))
        } finally { f.close() }
    }

    fun testEveryOrdinaryRequestKeepsTheSameDeadlineWithoutAnExtraObservation() {
        val actions = listOf<(String) -> Pair<PhoneAction, String>>(
            { id -> PhoneAction.Tap(id, 1) to Proto.OP_TAP },
            { id -> PhoneAction.Tap(id, 1, long = true) to Proto.OP_TAP },
            { id -> PhoneAction.Type(id, 1, "value", submit = false) to Proto.OP_TEXT },
            { id -> PhoneAction.Type(id, 1, "value", submit = true) to Proto.OP_TEXT },
            { id -> PhoneAction.Scroll(id, 1, PhoneAction.Direction.DOWN) to Proto.OP_SCROLL },
            { id -> PhoneAction.Scroll(id, null, PhoneAction.Direction.DOWN) to Proto.OP_SCROLL },
            { id -> PhoneAction.Key(id, PhoneAction.GlobalKey.BACK) to Proto.OP_KEY },
        )
        for (makeAction in actions) {
            val f = Fixture()
            try {
                f.ready()
                val (action, op) = makeAction(f.screenId)
                val result = f.withDeadline { f.display.perform(action) }
                assertTrue(action.toString(), result.ok)
                assertEquals(listOf(op), f.operations())
                assertEquals(DEADLINE, f.requests.single().get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            } finally { f.close() }
        }
    }

    fun testOptionalMissingRowPreservesAnotherBoundRowOnlyAfterAReadableSameAppRefusal() {
        for (scenario in listOf("same", "boundedReadable", "otherProfile", "unknownProfile", "otherSourceDenied", "missingSources", "invalidSources",
                "incomplete", "badFlags", "notReady", "retiredDuringPolicy", "policyError", "hidden", "noFrame", "attempted", "required")) {
            val preserves = scenario == "same" || scenario == "boundedReadable"
            val f = Fixture()
            try {
                val first = f.openList("first")
                val source = f.respond
                f.respond = { request -> source(request).apply {
                    putStringArray(Proto.A_LABEL, arrayOf("second"))
                    putStringArray(Proto.A_LABEL_HASH, arrayOf(BackgroundTree.labelHash("second", "", false, false, false)))
                } }
                val second = f.display.observe(detail = true, image = false).id
                assertTrue(f.display.commitReturnedObservation(second))
                val firstRef = checkNotNull(f.display.nativeReference(first) { true })
                val secondRef = checkNotNull(f.display.nativeReference(second) { true })
                f.requests.clear()
                var skipped = false
                f.respond = { request -> f.frameReply(f.ack(request)).apply {
                    putBoolean(Proto.OK, false)
                    putString(Proto.ERROR, "targetMatchRefused")
                    putBoolean(Proto.ACTION_ATTEMPTED, scenario == "attempted")
                    putBoolean(Proto.DISPATCH_TARGET_MISSING, true)
                    putIntArray(Proto.A_BOUNDS, intArrayOf(0, 0, 100, 100))
                    putInt(Proto.ELEMENT_OVERFLOW, if (scenario == "boundedReadable") 1 else 0)
                    putIntArray(Proto.A_REGION, intArrayOf(0))
                    putStringArray(Proto.A_STATES, arrayOf(""))
                    putStringArray(Proto.A_VIEW_ID, arrayOfNulls<String>(1))
                    putStringArray(Proto.A_INPUT_LABEL, arrayOfNulls<String>(1))
                    putBoolean(Proto.SECURE, false)
                    putBoolean(Proto.FRAME_NOT_READY, false)
                    putBoolean(Proto.TREE_COMPLETE, scenario != "incomplete")
                    putStringArray(Proto.DISPATCH_READ_PACKAGES, arrayOf(f.target.packageName))
                    if (scenario == "badFlags") remove(Proto.A_FLAGS)
                    if (scenario == "notReady") putBoolean(Proto.FRAME_NOT_READY, true)
                    if (scenario == "missingSources") remove(Proto.DISPATCH_READ_PACKAGES)
                    if (scenario == "invalidSources") putStringArray(Proto.DISPATCH_READ_PACKAGES, arrayOf("other.app"))
                    if (scenario == "unknownProfile") remove(Proto.TARGET_UID)
                    if (scenario == "otherProfile") putInt(Proto.TARGET_UID, f.target.uid + 1)
                    if (scenario == "hidden") putBoolean(Proto.SECURE, true)
                    if (scenario == "noFrame") remove(Proto.COUNT)
                    if (scenario == "otherSourceDenied") putStringArray(Proto.DISPATCH_READ_PACKAGES, arrayOf(f.target.packageName, "other.app"))
                } }
                val failure = runCatching {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1000L }, nativeReference = firstRef,
                        onNativeTargetMissing = if (scenario == "required") null else ({ skipped = true }))) {
                        f.display.perform(PhoneAction.Tap(first, 1), { true }, null) { packages ->
                            if (scenario == "retiredDuringPolicy") {
                                f.respond = f::ack
                                assertTrue(f.display.release())
                            }
                            check(scenario != "policyError") { "policy unavailable" }
                            "other.app" !in packages
                        }
                    }.value
                }
                if (scenario == "policyError") assertEquals("policy unavailable", failure.exceptionOrNull()?.message)
                else assertFalse(scenario, failure.getOrThrow().ok)
                assertNull(scenario, f.display.nativeReference(second) { true })
                assertEquals(scenario, preserves, skipped)
                f.respond = f::ack
                val next = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1000L }, nativeReference = secondRef)) {
                    f.display.perform(PhoneAction.Tap(second, 1))
                }.value
                assertEquals(scenario, preserves, next.ok)
                val sent = f.requests.filter { it.getString(Proto.OP) == Proto.OP_TAP }
                assertEquals(scenario, if (preserves) listOf("first", "second") else listOf("first"),
                    sent.map { it.getString(Proto.EXPECT_LABEL) })
                val operations = if (scenario == "retiredDuringPolicy") listOf(Proto.OP_TAP, Proto.OP_RELEASE)
                    else List(sent.size) { Proto.OP_TAP }
                assertEquals(scenario, operations, f.operations())
            } finally { f.close() }
        }
    }

    fun testAnExistingWaitWithoutAnAbsoluteDeadlineKeepsTheOriginalRequestShape() {
        val f = Fixture()
        try {
            f.ready()
            val result = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1000L })) {
                f.display.perform(PhoneAction.Tap(f.screenId, 1))
            }.value
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_TAP), f.operations())
            assertFalse(f.requests.single().containsKey(Proto.ACTION_DEADLINE_ELAPSED_MS))
        } finally { f.close() }
    }

    fun testDetailedPreparationTapRetainsThePeerBoundsAndOrdinaryTapStaysCompact() {
        val detailed = tapResultFrame(preparing = true)
        assertTrue(detailed.complete)
        assertEquals(10, detailed.formatted.elements.single().bounds.left)
        assertFalse(detailed.snapshot.text.contains("@["))
        val ordinary = tapResultFrame(preparing = false)
        assertFalse(ordinary.complete)
        assertEquals(ordinary.snapshot.text, detailed.snapshot.text)
    }

    fun testDetailedPreparationCannotCompleteAMissingBoundPartialOrHiddenFrame() {
        assertFalse(tapResultFrame(preparing = true, bounds = false).complete)
        assertFalse(tapResultFrame(preparing = true, complete = false).complete)
        val omitted = tapResultFrame(preparing = true, overflow = 1)
        assertFalse(omitted.complete)
        assertEquals(1, omitted.formatted.hidden)
        val hidden = tapResultFrame(preparing = true, secure = true)
        assertTrue(hidden.snapshot.hidden)
        assertFalse(hidden.complete)
        assertFalse(hidden.snapshot.text.contains("row1"))
    }

    fun testPreparationCannotUseRowsBeyondTheCompactPublicPrefix() {
        val preparing = tapResultFrame(preparing = true, rows = 121)
        val ordinary = tapResultFrame(preparing = false, rows = 121)
        assertEquals(120, preparing.formatted.elements.size)
        assertEquals(ordinary.snapshot.text, preparing.snapshot.text)
        assertFalse(preparing.snapshot.text.contains("row121"))
        assertFalse(preparing.complete)
        assertFalse(ordinary.complete)
    }

    private fun tapResultFrame(preparing: Boolean, bounds: Boolean = true, complete: Boolean = true,
                               secure: Boolean = false, overflow: Int = 0, rows: Int = 1): RuntimeFrame {
        val f = Fixture()
        try {
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_PROBE -> putInt(Proto.RUNTIME_WAIT, 1)
                    Proto.OP_TAP, Proto.OP_OBSERVE -> {
                        putInt(Proto.COUNT, rows)
                        putStringArray(Proto.A_ROLE, Array(rows) { "文本" })
                        putStringArray(Proto.A_LABEL, Array(rows) { "row${it + 1}" })
                        putIntArray(Proto.A_FLAGS, IntArray(rows))
                        putIntArray(Proto.A_INDENT, IntArray(rows))
                        putBoolean(Proto.SECURE, secure)
                        putBoolean(Proto.TREE_COMPLETE, complete)
                        putInt(Proto.ELEMENT_OVERFLOW, overflow)
                        if (bounds) putIntArray(Proto.A_BOUNDS, IntArray(rows * 4) { 10 + it % 4 * 10 })
                    }
                }
            } }
            f.ready()
            val result = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1L }, fullResultScreen = true, preparingInput = preparing)) {
                f.display.perform(PhoneAction.Tap(f.screenId, 1))
            }.value
            assertTrue(result.message, result.ok)
            assertEquals(1, f.requests.count { it.getString(Proto.OP) == Proto.OP_TAP && it.get(Proto.RUNTIME_WAIT) == 1 })
            val frame = checkNotNull(f.display.runtimeFrame(checkNotNull(result.screen).id))
            assertEquals(setOf(f.target.packageName), frame.snapshot.readPackages)
            return frame
        } finally { f.close() }
    }

    fun testACoordinateRequestRetainsItsOriginalNonceAndCarriesTheSameDeadline() {
        val f = Fixture()
        try {
            f.ready()
            f.coordinates()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_COORDINATE) f.coordinateReply(this)
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.TapXY(f.screenId, 4, 5)) }
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_COORDINATE), f.operations())
            val request = f.requests.single()
            assertEquals(DEADLINE, request.get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertEquals("original-nonce", request.getString(Proto.COORDINATE_OBSERVATION))
            assertFalse(request.containsKey(Proto.RUNTIME_WAIT))
        } finally { f.close() }
    }

    fun testAValidCoordinateDeadlineReceiptStaysDistinctFromAnUnconfirmedReply() {
        for (validReceipt in listOf(true, false)) {
            val f = Fixture()
            try {
                f.ready()
                f.coordinates()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_COORDINATE) {
                        f.coordinateReply(this)
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, false)
                        if (!validReceipt) putString(Proto.COORDINATE_OBSERVATION, "different-nonce")
                    }
                } }
                val result = f.withDeadline { f.display.perform(PhoneAction.TapXY(f.screenId, 4, 5)) }
                assertFalse(result.ok)
                assertEquals(validReceipt, result.deadlineReached)
                assertEquals(listOf(Proto.OP_COORDINATE), f.operations())
            } finally { f.close() }
        }
    }

    fun testCollectingKeepsItsRowsAndPagesWhenAnInternalScrollMeetsTheDeadline() {
        val f = Fixture(clock = { DEADLINE - 1000L })
        try {
            f.openList(label = "")
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_OBSERVE -> {
                        putInt(Proto.COUNT, 2)
                        putStringArray(Proto.A_ROLE, arrayOf("列表", "文本"))
                        putStringArray(Proto.A_LABEL, arrayOf("", "row-one"))
                        putIntArray(Proto.A_FLAGS, intArrayOf(Proto.FLAG_SCROLLABLE, 0))
                        putIntArray(Proto.A_INDENT, intArrayOf(0, 1))
                        putBoolean(Proto.TREE_COMPLETE, true)
                        putInt(Proto.OBSERVE_TARGET_VERSION, 1)
                        putString(Proto.OBSERVE_TARGET_RESULT, "found")
                        putInt(Proto.OBSERVE_TARGET_INDEX, 1)
                    }
                    Proto.OP_SCROLL -> {
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, false)
                    }
                }
            } }
            val result = f.withDeadline { f.display.collect(f.screenId, 1, 2, null) }
            assertEquals(listOf("row-one"), result.items)
            assertEquals(1, result.pages)
            assertTrue(result.deadlineReached)
            assertNull(result.rejection)
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_SCROLL), f.operations())
            val scroll = f.requests.last()
            assertEquals(DEADLINE, scroll.get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertFalse(scroll.containsKey(Proto.RUNTIME_WAIT))
            assertFalse(scroll.containsKey(Proto.CAPTURE_DISPATCH_OBSERVATION))
        } finally { f.close() }
    }

    fun testAQueuedSubmitRefusalKeepsOnlyTheOriginalAcceptedInputReceipt() {
        for (inputApplied in listOf(false, true)) {
            val f = Fixture()
            try {
                f.ready()
                f.respond = { request -> f.ack(request).apply {
                    putString(Proto.PENDING_SEARCH_SUBMIT, "original")
                    putBoolean(Proto.SEARCH_SUBMIT_INPUT_APPLIED, inputApplied)
                    putBoolean(Proto.ACCEPTED, inputApplied)
                    putBundle(Proto.SEARCH_SUBMIT_TARGET, Bundle().apply {
                        putInt(Proto.COUNT, 1)
                        putStringArray(Proto.A_ROLE, arrayOf("输入框"))
                        putStringArray(Proto.A_LABEL, arrayOf("field"))
                        putIntArray(Proto.A_INDENT, intArrayOf(0))
                        putIntArray(Proto.A_FLAGS, intArrayOf(Proto.FLAG_EDITABLE))
                    })
                } }
                val result = f.display.perform(PhoneAction.Type(f.screenId, 1, "private-value", submit = true))
                val pending = checkNotNull(result.pendingSearchSubmit)
                var allowed = true
                f.beforeSend = { allowed = false }
                try {
                    val stopped = pending.perform { allowed }
                    assertFalse(stopped.ok)
                    assertEquals(stopped.message, inputApplied, stopped.message.contains("已接受文字请求"))
                    if (inputApplied) {
                        assertFalse(stopped.stoppedBeforeWrite)
                        assertTrue(stopped.message, stopped.message.contains("没有继续提交"))
                    }
                    assertFalse(stopped.message.contains("private-value"))
                    assertFalse(pending.perform { true }.ok)
                    assertEquals(listOf(Proto.OP_TEXT), f.operations())
                } finally { f.beforeSend = {}; pending.close() }
            } finally { f.close() }
        }
    }

    fun testADeadlineAfterAcceptedTextRetainsItsPartialEffectReceipt() {
        val f = Fixture()
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                    putBoolean(Proto.OK, false)
                    putString(Proto.ERROR, "deadlineReached")
                    putBoolean(Proto.ACTION_ATTEMPTED, true)
                    putBoolean(Proto.ACCEPTED, true)
                    putString(Proto.READBACK, "private-value")
                }
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.Type(f.screenId, 1, "private-value", submit = true)) }
            assertFalse(result.ok)
            assertTrue(result.deadlineReached)
            assertTrue(result.message, result.message.contains("已接受文字请求"))
            assertFalse(result.message, result.message.contains("尚未开始执行"))
            assertFalse(result.message, result.message.contains("private-value"))
            assertEquals(listOf(Proto.OP_TEXT), f.operations())
        } finally { f.close() }
    }

    fun testFocusOnlyAndNoAttemptDeadlineRepliesKeepDifferentFacts() {
        for (attempted in listOf(false, true)) {
            val f = Fixture()
            try {
                f.ready()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, attempted)
                    }
                } }
                val result = f.withDeadline { f.display.perform(PhoneAction.Type(f.screenId, 1, "value", submit = true)) }
                assertFalse(result.ok)
                assertTrue(result.deadlineReached)
                assertEquals(!attempted, result.message.contains("尚未开始执行"))
                assertEquals(attempted, result.message.contains("部分效果"))
                assertFalse(result.message.contains("已接受文字请求"))
                assertEquals(listOf(Proto.OP_TEXT), f.operations())
            } finally { f.close() }
        }
    }

    fun testADeadlineReplyMissingItsAttemptFactDoesNotInventAnUnexecutedAction() {
        val f = Fixture()
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                    putBoolean(Proto.OK, false)
                    putString(Proto.ERROR, "deadlineReached")
                }
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.Type(f.screenId, 1, "value", submit = true)) }
            assertFalse(result.ok)
            assertFalse(result.deadlineReached)
            assertFalse(result.message, result.message.contains("尚未开始执行"))
            assertEquals(listOf(Proto.OP_TEXT), f.operations())
        } finally { f.close() }
    }

    fun testABaselineReadCrossingTheParentDeadlineStopsBeforeTheTapWithoutInterruptingTheCaller() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                    f.frameReply(this)
                    now = 102L
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                f.display.perform(PhoneAction.Tap(f.screenId, 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertFalse(observed.value.ok)
            assertTrue(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testRetainedCollectionUsesOnlyTheRequestedAppWhenUidIsMissing() {
        checkFirstRetainedPage("example.app", null)
        checkFirstRetainedPage("example.app", null, latestApp = PhoneAppIdentity("example.app", 20234),
            conflictingProfiles = true)
    }

    fun testRetainedCollectionUsesAnExplicitUidAndDoesNotAcquireACoordinateImage() {
        checkFirstRetainedPage("example.app", 10123)
        checkFirstRetainedPage("example.app", 10124, CollectRejection.INVALID_TARGET)
        val otherProfile = PhoneAppIdentity("example.app", 20234)
        checkFirstRetainedPage("example.app", 10123, latestApp = otherProfile)
        checkFirstRetainedPage("example.app", otherProfile.uid, CollectRejection.INVALID_TARGET, otherProfile)
    }

    fun testRetainedCollectionRejectsAnotherNamedPackageAndRespectsReadPermission() {
        checkFirstRetainedPage("other.app", null, CollectRejection.INVALID_TARGET)
        checkFirstRetainedPage("other.app", 20234, CollectRejection.INVALID_TARGET)
        checkFirstRetainedPage("example.app", null, CollectRejection.READ_REFUSED)
    }

    private fun checkFirstRetainedPage(pkg: String, uid: Int?, expected: CollectRejection? = null,
                                       latestApp: PhoneAppIdentity = PhoneAppIdentity("other.app", 20234),
                                       conflictingProfiles: Boolean = false) {
        val f = Fixture()
        try {
            val original = f.openList()
            val retained = checkNotNull(f.display.nativeReference(original) { true })
            val listReply = f.respond
            f.respond = { request -> listReply(request).apply {
                putString(Proto.PKG, latestApp.packageName)
                putInt(Proto.TARGET_UID, latestApp.uid)
            } }
            val latest = f.display.observe(detail = true, image = false)
            assertEquals(latestApp.packageName, latest.packageName)
            assertTrue(f.display.commitReturnedObservation(latest.id))
            f.requests.clear()

            f.respond = { request -> listReply(request).apply {
                putString(Proto.PKG, pkg)
                if (uid == null) remove(Proto.TARGET_UID) else putInt(Proto.TARGET_UID, uid)
                putInt(Proto.COUNT, 2)
                putStringArray(Proto.A_ROLE, arrayOf("列表", "文本"))
                putStringArray(Proto.A_LABEL, arrayOf("rows", "item"))
                putIntArray(Proto.A_FLAGS, intArrayOf(Proto.FLAG_SCROLLABLE, 0))
                putIntArray(Proto.A_INDENT, intArrayOf(0, 1))
                val bounds = intArrayOf(0, 0, 100, 100, 0, 0, 100, 40)
                putIntArray(Proto.A_BOUNDS, bounds)
                putIntArray(Proto.A_NATIVE_BOUNDS, bounds)
                putIntArray(Proto.A_WINDOW_ID, intArrayOf(1, 1))
                putIntArray(Proto.A_CHECKED, intArrayOf(-1, -1))
                putStringArray(Proto.A_LABEL_HASH, arrayOf("rows", "item"))
                putIntArray(Proto.A_MATCH_COUNT, intArrayOf(1, 1))
                putStringArray(Proto.A_CLASS_NAME, arrayOf("android.widget.ListView", "android.widget.TextView"))
                putInt(Proto.COORDINATE_SCOPE_VERSION, 1)
                putBoolean(Proto.COORDINATE_SCOPE_KNOWN, true)
            } }
            fun collect() = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L }, nativeReference = retained)) {
                f.display.collect(original, 1, 1, null, { true }, { expected != CollectRejection.READ_REFUSED })
            }.value
            if (conflictingProfiles) {
                val failure = runCatching { collect() }.exceptionOrNull()
                assertTrue(failure is IllegalStateException)
                assertEquals(Reasons.of("targetIdentityUnavailable"), failure?.message)
                assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
                // The ambiguous reply must not replace the latest returned profile.
                f.requests.clear()
                f.respond = listReply
                f.display.observe(detail = false, image = false)
                assertEquals(latestApp.uid, f.requests.single().get(Proto.TARGET_UID))
                return
            }
            val result = collect()
            assertEquals(expected, result.rejection)
            assertEquals(if (expected == null) listOf("item") else emptyList<String>(), result.items)
            assertEquals(if (expected == null) 1 else 0, result.pages)
            if (expected == CollectRejection.READ_REFUSED) {
                assertTrue(f.operations().isEmpty())
                assertNull(result.screen)
                return
            }
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
            val request = f.requests.single()
            assertEquals(f.target.packageName, request.getString(Proto.PKG))
            assertEquals(f.target.uid, request.get(Proto.TARGET_UID))
            assertEquals(1, request.get(Proto.OBSERVE_TARGET_VERSION))
            val screen = checkNotNull(result.screen)
            assertEquals(pkg, screen.packageName)
            assertEquals(uid != null, f.display.visualScope(screen.id) != null)
            assertNull(f.display.coordinateTarget(PhoneAction.TapXY(screen.id, 10, 10)))
        } finally { f.close() }
    }

    fun testSinglePageCollectUsesOneDetailedReadPastTheCompactLimit() {
        checkListAcrossCompactLimit(listId = 1, maxPages = 1)
    }

    fun testMultiPageCollectionRecognizesTheListFromTheDetailedRead() {
        checkListAcrossCompactLimit(listId = 121, maxPages = 2)
        checkListAcrossCompactLimit(listId = 120, maxPages = 2)
    }

    private fun checkListAcrossCompactLimit(listId: Int, maxPages: Int) {
        val f = Fixture()
        try {
            f.openList()
            val listReply = f.respond
            f.respond = { request -> listReply(request).apply {
                val count = if (request.getBoolean(Proto.DETAIL)) 131 else 120
                if (request.containsKey(Proto.OBSERVE_TARGET_VERSION)) {
                    putString(Proto.OBSERVE_TARGET_RESULT, if (listId <= count) "found" else "omitted")
                    putInt(Proto.OBSERVE_TARGET_INDEX, listId)
                }
                putInt(Proto.COUNT, count)
                putInt(Proto.ELEMENT_OVERFLOW, 131 - count)
                putStringArray(Proto.A_ROLE, Array(count) { if (it + 1 == listId) "列表" else "文本" })
                val labels = Array(count) { if (it + 1 == listId) "rows" else "item-$it" }
                putStringArray(Proto.A_LABEL, labels)
                val bounds = IntArray(count * 4) { if (it % 4 < 2) 0 else 100 }
                putIntArray(Proto.A_BOUNDS, bounds)
                putIntArray(Proto.A_NATIVE_BOUNDS, bounds)
                putIntArray(Proto.A_WINDOW_ID, IntArray(count) { 1 })
                putIntArray(Proto.A_CHECKED, IntArray(count) { -1 })
                putIntArray(Proto.A_MATCH_COUNT, IntArray(count) { 1 })
                putStringArray(Proto.A_CLASS_NAME, Array(count) { if (it + 1 == listId) "android.widget.ListView" else "android.widget.TextView" })
                putStringArray(Proto.A_LABEL_HASH, Array(count) { BackgroundTree.labelHash(labels[it], "", false, false, false) })
                putIntArray(Proto.A_FLAGS, IntArray(count) { if (it + 1 == listId) Proto.FLAG_SCROLLABLE else 0 })
                putIntArray(Proto.A_INDENT, IntArray(count) { if (it + 1 <= listId) 0 else 1 })
            } }
            val id = f.display.observe(detail = true, image = false).id
            assertTrue(f.display.commitReturnedObservation(id))
            f.requests.clear()
            val result = f.display.collect(id, listId, maxPages, if (maxPages == 1) null else "rows")
            if (maxPages == 1) {
                assertEquals((1..130).map { "item-$it" }, result.items)
                assertEquals("pageLimit", result.stopReason)
            } else {
                assertTrue(result.items.contains("rows"))
                assertEquals("untilMatched", result.stopReason)
            }
            assertEquals(1, result.pages)
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
            assertEquals(maxPages == 1 || listId > 120, f.requests.single().getBoolean(Proto.DETAIL))
        } finally { f.close() }
    }

    fun testCollectionChecksPermissionWhenTheFirstReadLeavesTheChannelQueue() {
        for (revokeSource in listOf(false, true)) {
            val f = Fixture(clock = { 98L })
            try {
                val id = f.openList()
                var allowed = true
                f.beforeSend = { allowed = false }
                val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 2L }, deadlineElapsedMs = 100L)) {
                    f.display.collect(id, 1, 2, null, { revokeSource || allowed }) { !revokeSource || allowed }
                }
                assertTrue(f.operations().isEmpty())
                assertEquals(0, observed.value.pages)
                assertTrue(observed.value.items.isEmpty())
                assertFalse(observed.value.deadlineReached)
                assertNull(observed.stop)
                assertEquals(if (revokeSource) CollectRejection.READ_REFUSED else null, observed.value.rejection)
            } finally { f.beforeSend = {}; f.close() }
        }
    }

    fun testCollectionPermissionCheckCannotCarryTheSendPastItsDeadline() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            val id = f.openList()
            var queued = false
            f.beforeSend = { queued = true }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now }, deadlineElapsedMs = 100L)) {
                f.display.collect(id, 1, 1, null, { true }) { if (queued) now = 100L; true }
            }
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.deadlineReached)
            assertEquals(0, observed.value.pages)
            assertTrue(f.operations().isEmpty())
        } finally { f.beforeSend = {}; f.close() }
    }

    fun testFollowingPageAtTheAbsoluteDeadlineKeepsOnlyCompletedPages() {
        for (expireAtSend in listOf(false, true)) {
            var now = 98L
            val f = Fixture(clock = { now })
            try {
                val id = f.openList("first")
                val listReply = f.respond
                f.beforeSend = {
                    if (expireAtSend && f.operations().lastOrNull() == Proto.OP_SCROLL) now = 100L
                }
                f.respond = { request -> listReply(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_OBSERVE && f.operations().count { it == Proto.OP_OBSERVE } == 2) {
                        putStringArray(Proto.A_LABEL, arrayOf("late"))
                        now = 100L
                    }
                } }
                val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 2L }, deadlineElapsedMs = 100L)) {
                    f.display.collect(id, 1, 2, null)
                }
                assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
                assertTrue(observed.value.deadlineReached)
                assertNull(observed.value.rejection)
                assertEquals(Reasons.of("deadlineReached"), observed.value.stopReason)
                assertEquals(1, observed.value.pages)
                assertEquals(listOf("first"), observed.value.items)
                assertEquals(setOf(f.target.packageName), observed.value.readPackages)
                assertEquals(if (expireAtSend) listOf(Proto.OP_OBSERVE, Proto.OP_SCROLL)
                    else listOf(Proto.OP_OBSERVE, Proto.OP_SCROLL, Proto.OP_OBSERVE), f.operations())
            } finally { f.beforeSend = {}; f.close() }
        }
    }

    fun testCollectionBaselineChecksItsDeadlineAtTheChannelSend() {
        for (expireBeforeSend in listOf(false, true)) {
            var now = 98L
            val f = Fixture(clock = { now })
            try {
                val id = f.openList()
                var baselines = 0
                f.beforeSend = { if (expireBeforeSend) now = 100L }
                val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                    deadlineElapsedMs = 100L, onBeforeDispatch = { baselines++ })) {
                    f.display.collect(id, 1, 1, null)
                }
                assertFalse(Thread.currentThread().isInterrupted)
                assertNull(observed.value.rejection)
                if (expireBeforeSend) {
                    assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
                    assertTrue(observed.value.deadlineReached)
                    assertEquals(0, baselines)
                    assertEquals(0, observed.value.pages)
                    assertNull(observed.value.screen)
                    assertTrue(f.operations().isEmpty())
                    assertNotNull(f.display.nativeReference(id) { true })
                } else {
                    assertNull(observed.stop)
                    assertFalse(observed.value.deadlineReached)
                    assertEquals(1, baselines)
                    assertEquals(1, observed.value.pages)
                    assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
                    assertEquals(1, f.requests.single().get(Proto.OBSERVE_TARGET_VERSION))
                }
            } finally { Thread.interrupted(); f.close() }
        }
    }

    fun testCollectionBaselineDoesNotTurnRevocationOrInterruptionIntoADeadline() {
        for (interrupt in listOf(false, true)) {
            var now = 98L
            var usable = true
            val caller = Thread.currentThread()
            val f = Fixture(clock = { now }, canUse = { usable })
            try {
                val id = f.openList()
                f.beforeSend = {
                    if (interrupt) caller.interrupt() else usable = false
                    now = 102L
                }
                assertInterrupted {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                        deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                        f.display.collect(id, 1, 1, null)
                    }
                }
                assertTrue(f.operations().isEmpty())
            } finally {
                Thread.interrupted()
                usable = true
                f.beforeSend = {}
                f.close()
            }
        }
    }

    fun testAnExpiredCollectionBaselineIsNotReportedAsReadPermissionRefusal() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            val id = f.openList()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                    f.frameReply(this)
                    now = 102L
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                f.display.collect(id, 1, 2, null)
            }
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.deadlineReached)
            assertNull(observed.value.rejection)
            assertTrue(observed.value.items.isEmpty())
            assertEquals(0, observed.value.pages)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testAnAcceptedTapKeepsItsAckWhenTheConditionReadFindsTheParentDeadline() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TAP) {
                    f.frameReply(this)
                    now = 102L // The original peer accepted the tap before its reply arrived.
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, condition = { ConditionCheck.Pending })) {
                f.display.perform(PhoneAction.Tap(f.screenId, 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.ok)
            assertEquals("已在后台屏执行", observed.value.message)
            assertFalse(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_TAP), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testAParentPostReadDeadlineRetiresOldNumbersBeforeTheNextCoreTap() {
        var now = 98L
        val f = Fixture(clock = { now })
        val tasks = PhoneTasks()
        val observations = PhoneTaskObservations(tasks)
        var confirmations = 0
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies()
            override fun isLocked() = false
            override fun driver(screen: PhoneScreen) = f.display.takeIf { screen == PhoneScreen.BACKGROUND }
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) =
                driver(screen)?.let { observations.bind(it, owner) }
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { confirmations++; return Decision.ALLOW_ONCE }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) {}
            }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "background unavailable"
            override fun system() = error("no system launch")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
        }, tasks, ActionLog())
        try {
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_PROBE -> putInt(Proto.RUNTIME_WAIT, 1)
                    Proto.OP_OBSERVE -> f.frameReply(this)
                    Proto.OP_TAP -> {
                        f.frameReply(this)
                        now = 102L // The peer accepted the write; only its post-read is out of time.
                    }
                }
            } }
            f.ready()
            val first = core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true))
            assertFalse(first.text, first.isError)
            val oldId = checkNotNull(Regex("屏幕 (b[0-9]+)").find(first.text)).groupValues[1]
            assertNotNull(f.display.target(oldId, 1))
            f.requests.clear()

            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, condition = { ConditionCheck.Pending })) {
                f.display.perform(PhoneAction.Tap(oldId, 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.ok)
            assertEquals("已在后台屏执行", observed.value.message)
            assertFalse(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_TAP), f.operations())
            assertEquals(1, f.requests.last().getInt(Proto.RUNTIME_WAIT))
            val oldTarget = f.display.target(oldId, 1)
            val oldFrame = f.display.runtimeFrame(oldId)

            val next = core.call(PhoneToolCatalog.TAP, mapOf("screen" to oldId, "id" to 1))
            assertTrue(next.text, next.isError)
            assertTrue(next.text, next.text.contains("屏幕 $oldId 已经过期"))
            assertEquals("stale", core.log.last()?.decision)
            assertNull(oldTarget)
            assertNull(oldFrame)
            assertEquals(0, confirmations)
            // Core's existing stale path refreshes once, without submitting another numbered tap.
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_TAP, Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); core.worker.shutdown(); f.close() }
    }

    fun testCancellationAlreadyObservedAfterAReadIsNotReclassifiedByALaterDeadline() {
        for (interrupt in listOf(false, true)) {
            var now = 98L
            var usable = true
            val caller = Thread.currentThread()
            val f = Fixture(clock = { now }, canUse = { usable })
            try {
                f.ready()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                        f.frameReply(this)
                        if (interrupt) caller.interrupt() else usable = false
                        now = 102L
                    }
                } }
                assertInterrupted {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                        deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                        f.display.perform(PhoneAction.Tap(f.screenId, 1))
                    }
                }
                assertTrue(caller.isInterrupted)
                assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
            } finally { Thread.interrupted(); f.close() }
        }
    }

    fun testExhaustingOnlyTheOldDurationBudgetKeepsItsOriginalInterruptionBehavior() {
        for (absolute in listOf(null, 100L)) {
            val f = Fixture(clock = { 90L })
            try {
                f.ready()
                assertInterrupted {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 0L },
                        deadlineElapsedMs = absolute, onBeforeDispatch = {})) {
                        f.display.perform(PhoneAction.Tap(f.screenId, 1))
                    }
                }
                assertTrue(Thread.currentThread().isInterrupted)
                assertTrue(f.requests.isEmpty())
            } finally { Thread.interrupted(); f.close() }
        }
    }

    fun testActionDisplayReceiptCannotBeDiscardedByANeverCreatedRelease() {
        val f = Fixture()
        // Initial replies omit displayId. The first physical ID arrives on the action reply.
        f.ready()
        f.respond = { request -> f.ack(request).apply {
            if (request.getString(Proto.OP) == Proto.OP_KEY) putInt(Proto.DISPLAY_ID, 42)
        } }
        f.display.perform(PhoneAction.Key(f.screenId, PhoneAction.GlobalKey.BACK))
        assertEquals(listOf(Proto.OP_KEY), f.operations())
        f.respond = { request -> f.ack(request).apply {
            remove("released")
            remove(Proto.TASK_SCOPE_EMPTY)
            putBoolean("neverCreated", true)
        } }
        assertFalse(f.display.release())
        f.respond = f::ack
        assertTrue(f.display.release())
        assertEquals(listOf(Proto.OP_KEY, Proto.OP_RELEASE, Proto.OP_RELEASE), f.operations())
    }
    fun testAnInitialRefusalWithAPositiveDisplayIdKeepsTheOriginalCleanupObligation() {
        val f = Fixture()
        f.respond = { request -> f.ack(request).apply {
            if (request.getString(Proto.OP) == Proto.OP_LAUNCH) {
                putBoolean(Proto.OK, false)
                putBoolean(Proto.SCOPE_ACCEPTED, false)
                putInt(Proto.DISPLAY_ID, 42)
            }
        } }
        assertTrue(runCatching { f.display.open(f.target) }.isFailure)
        f.respond = { request -> f.ack(request).apply {
            remove("released"); remove(Proto.TASK_SCOPE_EMPTY)
            putBoolean("neverCreated", true)
        } }
        assertFalse(f.display.release())
        f.respond = f::ack
        assertTrue(f.display.release())
        assertEquals(listOf(Proto.OP_PROBE, Proto.OP_LAUNCH, Proto.OP_RELEASE, Proto.OP_RELEASE), f.operations())
    }

    fun testReleaseRequiresAnUnambiguousReceiptForTheSameOwnerBeforeFreeingTheDisplay() {
        val f = Fixture()
        f.respond = { request -> f.ack(request).apply {
            if (request.getString(Proto.OP) == Proto.OP_LAUNCH) putInt(Proto.DISPLAY_ID, 42)
        } }
        f.ready()
        val invalid = listOf<Bundle.() -> Unit>(
            { remove(Proto.RELEASE_RECEIPT) },
            { putString(Proto.RELEASE_RECEIPT, "1") },
            { remove("released") },
            { remove(Proto.TASK_SCOPE_EMPTY) },
            { putBoolean(Proto.TASK_SCOPE_EMPTY, false) },
            { putBoolean("neverCreated", true) },
            { putBoolean("neverCreated", false) },
            { putString(Proto.OWNER, "a-different-owner") },
            { putBoolean(Proto.SCOPE_ACCEPTED, false) },
            { remove("released"); remove(Proto.TASK_SCOPE_EMPTY); putBoolean("neverCreated", true) },
            { putBoolean(Proto.OK, false) },
            { putString(Proto.ERROR, "taskScreenRetained") },
        )
        for (change in invalid) {
            f.respond = { request -> f.ack(request).apply(change) }
            assertFalse(f.display.release())
            assertNull(f.display.foregroundPackage())
            assertNull(f.display.runtimeFrame("b7"))
        }
        f.respond = f::ack
        assertTrue(f.display.release())
        assertEquals(List(invalid.size + 1) { Proto.OP_RELEASE }, f.operations())

        val never = Fixture()
        never.respond = { request -> never.ack(request).apply {
            if (request.getString(Proto.OP) == Proto.OP_LAUNCH) {
                putBoolean(Proto.OK, false)
                putString(Proto.ERROR, "deviceUnavailable")
            }
        } }
        assertFalse(never.display.open(never.target).ok)
        never.respond = { request -> never.ack(request).apply {
            remove("released")
            remove(Proto.TASK_SCOPE_EMPTY)
            putBoolean("neverCreated", true)
        } }
        assertTrue(never.display.release())
    }

    private fun assertInterrupted(block: () -> Unit) {
        var failure: Throwable? = null
        try { block() } catch (error: Throwable) { failure = error }
        assertTrue("Expected InterruptedException, got $failure", failure is InterruptedException)
    }

    private class Fixture(clock: () -> Long = SystemClock::elapsedRealtime, canUse: () -> Boolean = { true },
                          packageName: String = "example.app", installedPackage: String = SafetyRules.OWN_PACKAGE) {
        val target = PhoneAppIdentity(packageName, 10123)
        val requests = mutableListOf<Bundle>()
        var beforeSend: () -> Unit = {}
        var respond: (Bundle) -> Bundle = ::ack
        private val peer = object : PrivilegedChannel {
            override val backgroundLimit = 1
            override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle {
                this@Fixture.beforeSend()
                beforeSend()
                requests += Bundle(request)
                return respond(request)
            }
            override fun alive() = true
            override fun close() {}
        }
        val display = BackgroundDisplay(channelProvider = { peer }, mayUse = canUse, installedPackage = installedPackage,
            admitUse = { it(); true }, elapsedRealtime = clock)

        fun ack(request: Bundle) = Bundle().apply {
            putBoolean(Proto.OK, true)
            putInt(Proto.OWNER_SCOPE_VERSION, 1)
            putString(Proto.OWNER, request.getString(Proto.OWNER))
            if (request.getString(Proto.OP) == Proto.OP_RELEASE) {
                putInt(Proto.RELEASE_RECEIPT, 1)
                putBoolean("released", true)
                putBoolean(Proto.TASK_SCOPE_EMPTY, true)
                return@apply
            }
            putBoolean(Proto.SCOPE_ACCEPTED, true)
            putInt(Proto.TARGET_IDENTITY_VERSION, 1)
            putString(Proto.PKG, target.packageName)
            putInt(Proto.TARGET_UID, target.uid)
        }

        lateinit var screenId: String
            private set

        fun ready() {
            val peerReply = respond
            try {
                openFrame("输入框", "field", Proto.FLAG_EDITABLE or Proto.FLAG_SCROLLABLE, "android.widget.EditText")
            } finally { respond = peerReply }
        }

        fun openList(label: String = "rows") = openFrame("列表", label, Proto.FLAG_SCROLLABLE, "android.widget.ListView")

        private fun openFrame(role: String, label: String, flags: Int, className: String): String {
            assertTrue(display.open(target).ok)
            respond = { request -> ack(request).apply {
                putInt(Proto.COUNT, 1)
                putStringArray(Proto.A_ROLE, arrayOf(role))
                putStringArray(Proto.A_LABEL, arrayOf(label))
                putIntArray(Proto.A_FLAGS, intArrayOf(flags))
                putIntArray(Proto.A_INDENT, intArrayOf(0))
                val bounds = intArrayOf(0, 0, 100, 100)
                putIntArray(Proto.A_BOUNDS, bounds)
                putInt(Proto.ELEMENT_OVERFLOW, 0)
                putBoolean(Proto.TREE_COMPLETE, true)
                putInt(Proto.ELEMENT_MATCH_VERSION, BackgroundTargetMatch.VERSION)
                putIntArray(Proto.A_WINDOW_ID, intArrayOf(1))
                putIntArray(Proto.A_NATIVE_BOUNDS, bounds)
                putIntArray(Proto.A_CHECKED, intArrayOf(-1))
                putStringArray(Proto.A_LABEL_HASH, arrayOf(BackgroundTree.labelHash(label, "", false, false, false)))
                putIntArray(Proto.A_MATCH_COUNT, intArrayOf(1))
                putStringArray(Proto.A_CLASS_NAME, arrayOf(className))
                if (request.containsKey(Proto.OBSERVE_TARGET_VERSION)) {
                    putInt(Proto.OBSERVE_TARGET_VERSION, 1)
                    putString(Proto.OBSERVE_TARGET_RESULT, "found")
                    putInt(Proto.OBSERVE_TARGET_INDEX, 1)
                }
            } }
            screenId = display.observe(detail = true, image = false).id
            assertTrue(display.commitReturnedObservation(screenId))
            requests.clear()
            return screenId
        }

        fun coordinates() {
            set("coordinateSupported", true)
            val images = BackgroundDisplay::class.java.getDeclaredField("coordinateImage")
                .apply { isAccessible = true }.get(display) as BackgroundCoordinateImage
            images.publishScope(screenId, true, display.ownerToken, target)
            images.candidate(screenId, BackgroundCoordinateImage.Receipt("original-nonce", 40, 40))
            display.acceptVisualObservation(screenId)
        }

        fun coordinateReply(reply: Bundle) = reply.apply {
            putInt(Proto.BACKGROUND_COORDINATES, 1)
            putString(Proto.COORDINATE_OBSERVATION, "original-nonce")
            putInt(Proto.COORDINATE_WIDTH, 40)
            putInt(Proto.COORDINATE_HEIGHT, 40)
            putBoolean(Proto.ACTION_ATTEMPTED, true)
        }

        fun frameReply(reply: Bundle) = reply.apply {
            putInt(Proto.COUNT, 1)
            putStringArray(Proto.A_ROLE, arrayOf("文本"))
            putStringArray(Proto.A_LABEL, arrayOf("ready"))
            putIntArray(Proto.A_FLAGS, intArrayOf(0))
            putIntArray(Proto.A_INDENT, intArrayOf(0))
        }

        fun <T> withDeadline(block: () -> T): T = display.withRuntimeWait(
            RuntimeWait(remainingMs = { 1000L }, deadlineElapsedMs = DEADLINE), block).value

        fun operations(): List<String?> = requests.map { it.getString(Proto.OP) }
        fun close() { assertTrue(display.release()) }
        private fun set(name: String, value: Any?) {
            BackgroundDisplay::class.java.getDeclaredField(name).apply { isAccessible = true }.set(display, value)
        }
    }

    companion object {
        private const val DEADLINE = 123_456L
    }
}
