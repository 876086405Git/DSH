package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundCoordinateImage
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeConditions
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDispatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** Real formatter, Core, Gate, owner ledger and candidate states; pixel/driver IO is a port. */
class PhoneOcrPublicationTest {
    private class Fixture(val which: PhoneScreen, value: String = CARD,
                          val publicImage: Boolean = true, nativeValue: String = "Native",
                          redactionSucceeded: Boolean = true, val candidate: Boolean = true,
                          val nativeComplete: Boolean = false, val freshReadIds: Boolean = false,
                          val returnPreviousRaw: Boolean = false) : AutoCloseable {
        var id = "${which.prefix}1"
            private set
        val tasks = PhoneTasks()
        val ledger = PhoneTaskObservations(tasks)
        val main = MainVisualState(Any())
        val background = BackgroundCoordinateImage()
        val bytes = byteArrayOf(1, 2)
        val native = ScreenFormat.format(ScreenInput(screenId = id, appLabel = "Example", packageName = PKG,
            screenWidth = 300, screenHeight = 200, keyboardShown = false, windows = listOf(
                UiWindow(1, WindowKind.APP, PKG, null, Box(0, 0, 300, 200), UiNode(ref = 1,
                    className = "android.widget.Button", text = nativeValue,
                    clickable = true, actionClick = true, bounds = Box(10, 40, 120, 70))))))
        val raw = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            LocalOcrResult.Line(value, 10, 10, 290, 35),
            LocalOcrResult.Line("Continue", 10, 100, 120, 130))), 300, 200,
            VisualBounds(0, 0, 300, 200), ImageGeometry(0, 0, 1f, 1f, 300, 200))
            .copy(redactedImage = bytes.takeIf { redactionSucceeded })
        val ocr = if (candidate) raw.numbered(2, 1, PKG) else raw.readOnly()
        val point = ocr.elements.singleOrNull()?.coordinate
        var next = ocr.publish(ScreenSnapshot(id, native.text + "\n" + ocr.text, "Example", PKG,
            poorTree = true, image = bytes.takeIf { publicImage }, imageMime = "image/jpeg".takeIf { publicImage },
            readPackages = setOf(PKG), imageReadPackages = setOf(PKG)), native.text)
        var policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS, denyPackages = emptyList())
        var readPolicy: () -> PhonePolicies = { policy }
        var onFrame: () -> Unit = {}
        var reads = 0
        var sends = 0
        var accepts = 0
        var rejects = 0
        var acquisitions = 0
        var waits = 0
        private var previousRaw: RuntimeFrame? = null
        val physical = object : PhoneDriver {
            override val screen = which
            override fun availability() = Availability(true)
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                if (freshReadIds && reads > 0) {
                    if (returnPreviousRaw) previousRaw = runtimeFrame(id)
                    id = "${which.prefix}${reads + 1}"
                    val nativeText = native.text.replaceFirst("屏幕 ${which.prefix}1", "屏幕 $id")
                    next = ocr.publish(next.copy(id = id, text = nativeText + "\n" + ocr.text), nativeText)
                }
                reads++
                if (which == PhoneScreen.MAIN) {
                    main.observed(1, PKG); main.publish(id)
                    if (candidate) check(main.candidate(id, main.transitions()))
                } else {
                    background.publishScope(id, true, "owner", PhoneAppIdentity(PKG, 10123))
                    background.candidate(id, if (candidate) BackgroundCoordinateImage.Receipt("same-nonce", 300, 200) else null,
                        eligible = mapOf(1 to VisualBounds(0, 0, 300, 200)))
                }
                return next
            }
            override fun runtimeFrame(screenId: String): RuntimeFrame? {
                if (screenId != id) return previousRaw?.takeIf { it.snapshot.id == screenId }
                onFrame()
                return RuntimeFrame(next, ocr.appendTo(native, next.text), emptyList(), nativeComplete)
            }
            override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
                waits++
                // Return the driver's raw observation. Core must filter it again before the
                // real interpreter verifies the condition and decides whether to continue.
                return RuntimeDispatch(frame = runtimeFrame(id), waitedFor = WaitedFor.EXPECT)
            }
            override fun acceptVisualObservation(screenId: String) {
                accepts++
                if (which == PhoneScreen.MAIN) main.accept(screenId) else background.accept(screenId)
            }
            override fun rejectVisualObservation(screenId: String) {
                rejects++
                if (which == PhoneScreen.MAIN) main.reject(screenId) else background.reject(screenId)
            }
            override fun target(screenId: String, elementId: Int): TargetInfo? {
                if (screenId != id) return null
                if (elementId == 1) return TargetInfo(id, 1, "按钮", native.elements.single().label,
                    PKG, "Example", false, false, false)
                val element = ocr.elements.singleOrNull { it.id == elementId } ?: return null
                if (!candidateAccepted()) return null
                return TargetInfo(id, elementId, element.role, element.ocrText ?: element.label,
                    PKG, "Example", false, false, false, coordinate = element.coordinate)
            }
            override fun perform(action: PhoneAction): ActionResult {
                val allowed = if (action is PhoneAction.TapXY) {
                    if (which == PhoneScreen.MAIN) main.consume(action.screenId) else background.take(action.screenId) != null
                } else action is PhoneAction.Tap && action.elementId == 1
                if (allowed) sends++
                return ActionResult(allowed, "fixture dispatch")
            }
            override fun foregroundPackage() = PKG
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            override fun open(target: PhoneAppIdentity) = error("unused")
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = readPolicy()
            override fun isLocked() = false
            override fun gate(): UserGate? = null
            override fun driver(screen: PhoneScreen): PhoneDriver? {
                acquisitions++
                return physical.takeIf { screen == which }
            }
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver? =
                driver(screen)?.let { ledger.bind(it, owner) }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unavailable"
            override fun system(): SystemApi = error("unused")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun sleep(ms: Long) {}
        }, tasks, ActionLog())
        fun candidateAccepted(): Boolean = if (which == PhoneScreen.MAIN) main.imageAccepted(id)
            else background.targetAt(id, 50, 110) != null
        fun read() = core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (which == PhoneScreen.BACKGROUND), "image" to publicImage))
        fun tapOcr() = core.call(PhoneToolCatalog.TAP, mapOf("screen" to id, "id" to 2))
        fun runRead() = core.call(PhoneToolCatalog.RUN, mapOf("screen" to which.name.lowercase(),
            "steps" to listOf(mapOf("do" to "read"))))
        fun runCondition(condition: Map<String, Any>) = core.call(PhoneToolCatalog.RUN,
            mapOf("screen" to which.name.lowercase(), "steps" to listOf(
                mapOf("do" to "read", "expect" to condition, "timeout_ms" to 1),
                mapOf("do" to "read"))))
        fun cachedFrame(screenId: String = id): RuntimeFrame? = PhoneCore::class.java.getDeclaredMethod(
            "cachedFrame", PhoneTasks.Owner::class.java, String::class.java).apply { isAccessible = true }
            .invoke(core, checkNotNull(tasks.activeOwner()), screenId) as RuntimeFrame?
        override fun close() { core.worker.shutdown() }
    }

    private fun assertReadOnly(text: String) {
        assertFalse(text, text.contains("[2] 文字区域"))
        assertFalse(text, text.contains("方括号编号可用于 tap"))
        assertFalse(text, text.contains("point=("))
    }

    private fun retained(value: String, marker: String) {
        for (which in PhoneScreen.entries) Fixture(which, value).use { f ->
            val shown = f.read()
            assertFalse(shown.isError)
            assertSame(f.bytes, shown.image)
            assertTrue(shown.text.contains(marker))
            assertFalse(shown.text.contains(value))
            assertTrue(shown.text.contains("[2] 文字区域"))
            assertEquals(1, f.accepts); assertEquals(0, f.rejects)
            assertFalse(f.tapOcr().isError); assertEquals(1, f.sends)
            assertEquals(1, f.reads)
        }
    }

    @Test fun sameFrameMaskedCardKeepsImageNumberAndAcceptance() = retained(CARD, "«银行卡")
    @Test fun sameFrameMaskedIdKeepsImageNumberAndAcceptance() = retained(ID, "«身份证")

    @Test fun advancingThePublicWindowKeepsOnlyNativeFactsFromTheEarlierOcrScreen() {
        for (which in PhoneScreen.entries) for (driverRetainsRaw in listOf(false, true)) {
            Fixture(which, freshReadIds = true, returnPreviousRaw = driverRetainsRaw).use { f ->
                assertFalse(f.read().isError)
                val first = f.id
                assertSame(f.bytes, checkNotNull(f.cachedFrame()).snapshot.image)
                assertNotNull(checkNotNull(f.cachedFrame()).snapshot.ocrPublication)
                assertFalse(f.read().isError)
                val old = checkNotNull(f.cachedFrame(first))
                assertEquals(first, old.snapshot.id)
                assertEquals("Native", old.formatted.element(1)?.label)
                assertNull(old.formatted.element(2))
                assertTrue(old.formatted.readOnlyOcrTexts.isEmpty())
                assertTrue(old.unpublishedOcrTexts.isEmpty())
                assertNull(old.snapshot.ocrPublication)
                assertNull(old.snapshot.image)
                assertNull(old.snapshot.focus)
                assertTrue(old.snapshot.imageReadPackages.isEmpty())
                assertFalse("Continue" in old.snapshot.text)
                val now = checkNotNull(f.cachedFrame())
                assertNotEquals(first, now.snapshot.id)
                assertSame(f.bytes, now.snapshot.image)
                assertNotNull(now.snapshot.ocrPublication)
                assertNotNull(now.formatted.element(2)?.coordinate)
                assertEquals(2, f.reads)
            }
        }
    }

    @Test fun deliberateTextOnlyCandidateRetainsItsOriginalAuthority() {
        for (which in PhoneScreen.entries) Fixture(which, publicImage = false).use { f ->
            val shown = f.read()
            assertNull(shown.image); assertTrue(shown.text.contains("[2] 文字区域"))
            assertEquals(1, f.accepts); assertEquals(0, f.rejects)
            assertTrue(f.candidateAccepted())
            assertFalse(f.tapOcr().isError); assertEquals(1, f.sends)
        }
    }

    @Test fun nativeCardOrIdStillWithholdsMixedOcrImageAndCoordinates() {
        for (which in PhoneScreen.entries) for (value in listOf(CARD, ID))
            Fixture(which, nativeValue = value).use { f ->
                val shown = f.read()
                assertNull(shown.image); assertReadOnly(shown.text)
                assertTrue(shown.text.contains("Continue")); assertFalse(shown.text.contains(value))
                assertFalse(f.candidateAccepted()); assertEquals(0, f.accepts); assertEquals(1, f.rejects)
            }
    }

    @Test fun unknownMaskCannotUseTheOcrException() {
        for (which in PhoneScreen.entries) Fixture(which, redactionSucceeded = false).use { f ->
            val shown = f.read()
            assertNull(shown.image); assertReadOnly(shown.text)
            assertFalse(f.candidateAccepted()); assertEquals(0, f.accepts)
        }
    }

    @Test fun changedOrRemovedImageCannotBorrowTheOldMask() {
        for (which in PhoneScreen.entries) for (remove in listOf(false, true)) Fixture(which).use { f ->
            f.next = f.next.copy(image = if (remove) null else f.bytes.copyOf())
            val shown = f.read()
            assertNull(shown.image); assertReadOnly(shown.text)
            assertTrue(shown.text.contains("Continue")); assertFalse(f.candidateAccepted())
        }
    }

    @Test fun changedTextOrScreenCannotBorrowTheOldMask() {
        for (which in PhoneScreen.entries) for (field in listOf("text", "screen")) Fixture(which).use { f ->
            f.next = if (field == "text") f.next.copy(text = f.next.text + "\nnew native content")
                else f.next.copy(id = "${which.prefix}2")
            val shown = f.read()
            assertNull(shown.image); assertReadOnly(shown.text)
            assertFalse(shown.text.contains("Continue")); assertEquals(0, f.accepts)
        }
    }

    @Test fun secureAndDeniedSourcesStillWithdrawVisualPublication() {
        for (which in PhoneScreen.entries) for (case in listOf("secure", "image-source", "read-source", "own", "hidden"))
            Fixture(which).use { f ->
                f.next = when (case) {
                    "secure" -> f.next.copy(secure = true)
                    "image-source" -> f.next.copy(imageReadPackages = setOf("blocked"))
                    "read-source" -> f.next.copy(readPackages = setOf("blocked"))
                    "own" -> f.next.copy(packageName = SafetyRules.OWN_PACKAGE)
                    else -> f.next.copy(hidden = true)
                }
                f.policy = f.policy.copy(denyPackages = listOf("blocked"))
                val shown = f.read()
                assertNull(shown.image); assertReadOnly(shown.text)
                assertFalse("$which/$case", f.candidateAccepted()); assertEquals(0, f.accepts)
            }
    }

    @Test fun failedMaskOrAbsentCandidatePublishesOnlyReadOnlyText() {
        for (which in PhoneScreen.entries) Fixture(which, publicImage = false, candidate = false,
            redactionSucceeded = false).use { f ->
            val shown = f.read()
            assertNull(shown.image); assertReadOnly(shown.text)
            assertTrue(shown.text.contains("Continue")); assertFalse(f.candidateAccepted())
            assertEquals(0, f.sends)
        }
    }

    @Test fun withdrawingTheOcrProjectionBeforeDeliveryCannotVerifyAnEarlierWrite() {
        for (which in PhoneScreen.entries) {
            var sawLateWithdrawal = false
            fun observe(cut: Int): Int = Fixture(which, nativeComplete = true).use { f ->
                val imageSource = "example.image"
                f.next = f.next.copy(imageReadPackages = setOf(imageSource))
                assertFalse(f.read().isError)
                val owner = checkNotNull(f.tasks.activeOwner())
                val args = mapOf("screen" to which.name.lowercase(), "steps" to listOf(
                    mapOf("do" to "read", "expect" to mapOf("exists" to mapOf("text" to "Continue")))))
                val call = when (val prepared = f.core.prepareCall(PhoneToolCatalog.RUN, args, owner)) {
                    is Either.Right -> prepared.value
                    is Either.Left -> error(prepared.value.text)
                }
                call.operatorObservationOnly = true
                var observed = false
                var reads = 0
                f.onFrame = { observed = true }
                f.readPolicy = {
                    if (observed && ++reads >= cut) f.policy.copy(denyPackages = listOf(imageSource)) else f.policy
                }
                val out = f.core.call(call, f.core.worker)
                val plan = checkNotNull(out.nativePlanResult)
                val confirmed = PhoneOperatorBridge.output(out, "observeForVerification")["postScreenConfirmed"] == true
                if (cut == Int.MAX_VALUE) {
                    assertEquals(PlanOutcome.DONE, plan.outcome)
                    assertTrue(confirmed)
                } else if (plan.outcome == PlanOutcome.DONE && "[2] 文字区域" !in plan.screen.orEmpty()) {
                    sawLateWithdrawal = true
                    assertFalse("A withdrawn numbered OCR target cannot verify another write", confirmed)
                }
                assertEquals(0, f.sends)
                reads
            }
            val policyReads = observe(Int.MAX_VALUE)
            for (cut in 1..policyReads) observe(cut)
            assertTrue("Expected a final-publication withdrawal on $which", sawLateWithdrawal)
        }
    }

    @Test fun finalReadRefusalRevokesAnAlreadyAcceptedTextOnlyCandidate() {
        for (which in PhoneScreen.entries) Fixture(which, publicImage = false).use { f ->
            var acquiredBeforeFinalFilter = 0
            f.onFrame = {
                acquiredBeforeFinalFilter = f.acquisitions
                f.policy = f.policy.copy(denyPackages = listOf(PKG))
            }
            val output = f.runRead()
            assertReadOnly(checkNotNull(output.nativePlanResult).screen.orEmpty())
            assertEquals(1, f.accepts); assertTrue(f.rejects > 0)
            assertFalse(f.candidateAccepted()); assertEquals(1, f.reads)
            assertEquals(acquiredBeforeFinalFilter, f.acquisitions)
            // Clearing a read restriction cannot reconstruct evidence withheld from the reply.
            f.policy = f.policy.copy(denyPackages = emptyList())
            f.physical.acceptVisualObservation(f.id)
            assertFalse(f.candidateAccepted()); assertEquals(0, f.sends)
        }
    }

    @Test fun privateOcrOutsideTheTextBudgetStillRequiresTheActualMaskedImage() {
        val lines = (0 until 100).map { LocalOcrResult.Line("ordinary " + "a".repeat(132),
            0, it * 20, 600, it * 20 + 15) } + LocalOcrResult.Line(CARD, 0, 2020, 600, 2035)
        val ocr = LocalOcrVisual.format(LocalOcrResult.Recognized(lines), 600, 2400,
            VisualBounds(0, 0, 600, 2400), ImageGeometry(0, 0, 1f, 1f, 600, 2400)).numbered(1, 1, PKG)
        assertTrue(ocr.sensitiveText)
        assertFalse(ocr.text.contains("«银行卡"))
        val snapshot = ocr.publish(ScreenSnapshot("s1", ocr.text, "Example", PKG,
            image = byteArrayOf(1), imageMime = "image/jpeg"), "native")
        val gate = SafetyGate({ PhonePolicies(denyPackages = emptyList()) }, PhoneTasks(), { null })
        val shown = gate.filterScreen(snapshot)
        assertNull(shown.image)
        assertFalse(shown.text.contains("[1] 文字区域"))
        assertReadOnly(shown.text)
    }

    @Test fun aFilteredRuntimeFrameHasNoOcrSelectorsAndKeepsNativeTargets() {
        for (which in PhoneScreen.entries) Fixture(which, nativeValue = CARD).use { f ->
            f.read()
            val result = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to which.name.lowercase(),
                "steps" to listOf(mapOf("do" to "tap", "on" to mapOf("screen" to f.id, "id" to 2)))))
            assertTrue(result.isError); assertEquals(0, f.sends)
            val native = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to f.id, "id" to 1))
            assertFalse(native.isError); assertEquals(1, f.sends)
        }
    }

    @Test fun rejectionOfAnotherIdCannotRetireTheCurrentCandidate() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.read(); f.physical.rejectVisualObservation("${which.prefix}other")
            assertTrue(f.candidateAccepted())
            f.physical.rejectVisualObservation(f.id)
            assertFalse(f.candidateAccepted())
            f.physical.acceptVisualObservation(f.id)
            assertFalse(f.candidateAccepted())
        }
    }

    @Test fun visualWithdrawalKeepsNativeTargetCompletenessAndReadOnlyConditionSemantics() {
        Fixture(PhoneScreen.MAIN).use { f ->
            val original = checkNotNull(f.physical.runtimeFrame(f.id)).copy(
                complete = true, targetComplete = false, treeNodeVisits = 17,
                observationMetadataKeys = setOf("windows"))
            f.policy = f.policy.copy(denyPackages = listOf("blocked"))
            val gate = SafetyGate({ f.policy }, f.tasks, { null })
            val shown = gate.filterScreen(original.snapshot.copy(imageReadPackages = setOf("blocked")))
            val withdrawn = original.withoutOcrTargets(shown)

            assertNull(shown.image)
            assertTrue(shown.text.contains("Continue"))
            assertReadOnly(shown.text)
            assertTrue(withdrawn.complete)
            assertFalse(withdrawn.targetComplete)
            assertEquals(original.treeNodeVisits, withdrawn.treeNodeVisits)
            assertEquals(original.observationMetadataKeys, withdrawn.observationMetadataKeys)
            assertEquals(original.observationKeys, withdrawn.observationKeys)
            assertEquals(f.native.elements, withdrawn.formatted.elements)
            assertTrue(withdrawn.formatted.readOnlyOcrTexts.contains("Continue"))
            val selector = PlanSelector.Literal(text = "Continue")
            for (condition in listOf(PlanCondition.Exists(selector),
                PlanCondition.TextEquals(selector, "Continue"), PlanCondition.Gone(selector))) {
                assertEquals(ConditionCheck.Pending, RuntimeConditions.check(condition, withdrawn, null))
            }
        }
    }

    private fun textConditions(): List<Map<String, Any>> = listOf(
        mapOf("exists" to mapOf("text" to "Continue")),
        mapOf("text_equals" to mapOf("on" to mapOf("text" to "Continue"), "text" to "Continue")))

    @Test fun withheldOcrTextStopsTextAndExistsPlans() {
        for (which in PhoneScreen.entries) for (candidate in listOf(false, true))
            for (condition in textConditions()) Fixture(which, candidate = candidate,
                nativeComplete = true, freshReadIds = true).use { f ->
                f.next = f.next.copy(text = f.next.text + "\nchanged native content")
                val output = f.runCondition(condition)
                val result = checkNotNull(output.nativePlanResult)
                println("withheld $which candidate=$candidate ${condition.keys.single()}: " +
                    "${result.outcome} steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
                assertTrue(output.isError)
                assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
                assertEquals(1, result.stoppedAt)
                assertEquals(1, result.steps.size)
                assertNull(result.steps.single().satisfiedExpect)
                assertFalse(result.screen.orEmpty().contains("Continue"))
                assertEquals(1, f.reads)
                assertEquals(1, f.waits)
                assertEquals(0, f.sends)
                assertFalse(f.candidateAccepted())
            }
    }

    @Test fun visibleOcrTargetsCanSatisfyTextAndExistsPlans() {
        for (which in PhoneScreen.entries) for (image in listOf(false, true))
            for (condition in textConditions()) Fixture(which, publicImage = image,
                nativeComplete = true, freshReadIds = true).use { f ->
                val output = f.runCondition(condition)
                val result = checkNotNull(output.nativePlanResult)
                println("visible $which image=$image ${condition.keys.single()}: " +
                    "${result.outcome} steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
                assertFalse(result.message, output.isError)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(2, result.steps.size)
                assertNotNull(result.steps.first().satisfiedExpect)
                assertTrue(result.screen.orEmpty().contains("Continue"))
                assertEquals(2, f.reads)
                assertEquals(0, f.waits)
                assertEquals("${which.prefix}2", f.id)
                assertTrue(result.screen.orEmpty().contains("屏幕 ${f.id}"))
                assertTrue(f.candidateAccepted())
            }
    }

    @Test fun publishedReadOnlyOcrKeepsGonePendingInAPlan() {
        for (which in PhoneScreen.entries) for (candidate in listOf(false, true))
            Fixture(which, nativeValue = CARD, candidate = candidate, nativeComplete = true).use { f ->
                val output = f.runCondition(mapOf("gone" to mapOf("text" to "Continue")))
                val result = checkNotNull(output.nativePlanResult)
                println("read-only $which candidate=$candidate gone: ${result.outcome} " +
                    "steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
                assertTrue(output.isError)
                assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
                assertEquals(1, result.steps.size)
                assertNull(result.steps.single().satisfiedExpect)
                assertTrue(result.screen.orEmpty().contains("Continue"))
                assertReadOnly(result.screen.orEmpty())
                assertEquals(1, f.reads)
                assertEquals(1, f.waits)
                assertFalse(f.candidateAccepted())
            }
    }

    @Test fun withdrawalDropsOcrTextMissingFromReturnedScreen() {
        for (candidate in listOf(false, true)) for (changed in listOf("text", "screen"))
            Fixture(PhoneScreen.MAIN, candidate = candidate, nativeComplete = true).use { f ->
                val original = checkNotNull(f.physical.runtimeFrame(f.id))
                val changedSnapshot = if (changed == "text") original.snapshot.copy(text = "replacement")
                    else original.snapshot.copy(id = "s2")
                val shown = SafetyGate({ f.policy }, f.tasks, { null }).filterScreen(changedSnapshot)
                val withdrawn = original.copy(snapshot = changedSnapshot).withoutOcrTargets(shown)
                assertFalse(shown.text.contains("Continue"))
                assertTrue(withdrawn.formatted.elements.none { it.coordinate != null })
                assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
                    PlanCondition.Gone(PlanSelector.Literal(text = "Continue")), withdrawn, null))
                assertTrue("$candidate/$changed: ${withdrawn.formatted.readOnlyOcrTexts}",
                    withdrawn.formatted.readOnlyOcrTexts.isEmpty())
            }
    }

    @Test fun withdrawnOcrStillCannotProveGoneInAPlanWithACompleteNativeTree() {
        for (which in PhoneScreen.entries) for (candidate in listOf(false, true))
            Fixture(which, candidate = candidate, nativeComplete = true).use { f ->
                f.next = f.next.copy(text = f.next.text + "\nchanged native content")
                val output = f.runCondition(mapOf("gone" to mapOf("text" to "Continue")))
                val result = checkNotNull(output.nativePlanResult)
                println("withheld $which candidate=$candidate gone complete: ${result.outcome} " +
                    "steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
                assertTrue(output.isError)
                assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
                assertEquals(1, result.steps.size)
                assertNull(result.steps.single().satisfiedExpect)
                assertFalse(result.screen.orEmpty().contains("Continue"))
                assertEquals(1, f.reads)
                assertEquals(1, f.waits)
            }
    }

    @Test fun finalReadDenialStopsTextAndExistsPlans() {
        for (which in PhoneScreen.entries) for (condition in textConditions()) Fixture(which).use { f ->
            f.onFrame = { f.policy = f.policy.copy(denyPackages = listOf(PKG)) }
            val output = f.runCondition(condition)
            val result = checkNotNull(output.nativePlanResult)
            println("final-denial $which ${condition.keys.single()}: ${result.outcome} " +
                "steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
            assertTrue(output.isError)
            assertEquals(PlanOutcome.DENIED, result.outcome)
            assertEquals(1, result.stoppedAt)
            assertEquals(1, result.steps.size)
            assertNull(result.steps.single().satisfiedExpect)
            assertFalse(result.screen.orEmpty().contains("Continue"))
            assertEquals(1, f.reads)
            assertEquals(0, f.waits)
            assertEquals(0, f.sends)
            assertFalse(f.candidateAccepted())
        }
    }

    @Test fun repeatedSecureFilteringKeepsAlreadyPublishedReadOnlyText() {
        for (which in PhoneScreen.entries) for (candidate in listOf(false, true))
            Fixture(which, candidate = candidate, nativeComplete = true).use { f ->
                f.next = f.next.copy(secure = true)
                val output = f.runCondition(mapOf("gone" to mapOf("text" to "Continue")))
                val result = checkNotNull(output.nativePlanResult)
                println("secure-repeat $which candidate=$candidate gone: ${result.outcome} " +
                    "steps=${result.steps.size} reads=${f.reads} waits=${f.waits}")
                assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
                assertEquals(1, result.steps.size)
                assertEquals(1, f.reads)
                assertEquals(1, f.waits)
                assertTrue(result.screen.orEmpty().contains("Continue"))
                assertReadOnly(result.screen.orEmpty())

                val cached = checkNotNull(f.cachedFrame())
                assertEquals(result.screen, cached.snapshot.text)
                assertTrue(cached.formatted.readOnlyOcrTexts.contains("Continue"))
                assertTrue(cached.unpublishedOcrTexts.isEmpty())

                val gate = SafetyGate({ f.policy }, f.tasks, { null })
                val original = checkNotNull(f.physical.runtimeFrame(f.id))
                val first = original.withoutOcrTargets(gate.filterScreen(original.snapshot))
                val shownAgain = gate.filterScreen(first.snapshot)
                assertNotSame(first.snapshot, shownAgain)
                assertEquals(first.snapshot.id, shownAgain.id)
                assertEquals(first.snapshot.text, shownAgain.text)
                val second = first.withoutOcrTargets(shownAgain)
                assertTrue(first.formatted.readOnlyOcrTexts.contains("Continue"))
                assertEquals(first.formatted.readOnlyOcrTexts, second.formatted.readOnlyOcrTexts)
                assertTrue(second.unpublishedOcrTexts.isEmpty())
                assertTrue(second.formatted.elements.none { it.coordinate != null })
            }
    }

    @Test fun absentPublicationCannotPromoteNumberedOcrToPublicText() {
        Fixture(PhoneScreen.MAIN, nativeComplete = true).use { f ->
            val original = checkNotNull(f.physical.runtimeFrame(f.id))
            val withoutPublication = original.copy(snapshot = original.snapshot.copy(ocrPublication = null))
            val withdrawn = withoutPublication.withoutOcrTargets()
            assertEquals(original.formatted.readOnlyOcrTexts, withdrawn.formatted.readOnlyOcrTexts)
            assertFalse(withdrawn.formatted.readOnlyOcrTexts.contains("Continue"))
            assertTrue(withdrawn.unpublishedOcrTexts.contains("Continue"))
            val selector = PlanSelector.Literal(text = "Continue")
            for (condition in listOf(PlanCondition.Exists(selector),
                PlanCondition.TextEquals(selector, "Continue"), PlanCondition.Gone(selector))) {
                assertEquals(ConditionCheck.Pending, RuntimeConditions.check(condition, withdrawn, null))
            }
        }
    }

    companion object {
        private const val PKG = "example.app"
        private const val CARD = "4111 1111 1111 1111"
        private const val ID = "11010519491231002X"
    }
}
