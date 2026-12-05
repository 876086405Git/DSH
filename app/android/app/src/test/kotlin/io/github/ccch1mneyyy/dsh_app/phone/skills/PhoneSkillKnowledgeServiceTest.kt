package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyGate
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundReadObservation
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundRuntime
import io.github.ccch1mneyyy.dsh_app.phone.background.Element
import io.github.ccch1mneyyy.dsh_app.phone.background.ElementBounds
import io.github.ccch1mneyyy.dsh_app.phone.background.Region
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillKnowledgeServiceTest {
    @get:Rule val folder = TemporaryFolder()
    private val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val key = PhoneSkillRuns.Key("chat", "turn")
    private val app = "example.shop"
    private val next = PlanSelector.Literal(viewId = "example:id/next")
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val first = PlanSelector.Literal(viewId = "example:id/first")
    private val second = PlanSelector.Literal(viewId = "example:id/second")
    private val conjunction = PlanCondition.AllOf(listOf(PlanCondition.Exists(first), PlanCondition.Exists(second)))
    private val native get() = File(folder.root, "native")
    private val knowledge get() = File(native, "knowledge.json")
    private var learning = true
    private var readPolicy = PhonePolicies()
    private val readGate = SafetyGate({ readPolicy }, PhoneTasks(), { null })
    private val service = PhoneSkillService(runs, { learning }, { learning = it }, { true }, { "Draft a procedure" }, {},
        readRefusal = { readGate.checkRead(it, null) })
    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, { it }, { it }, { 23L })
    }

    private fun frame(firstVisible: Boolean = true, secondVisible: Boolean = true, pkg: String? = app,
                      privateResult: String? = null): RuntimeFrame {
        val bounds = Box(0, 0, 400, 800)
        val nodes = mutableListOf(
            UiNode(text = "Next", viewId = "example:id/next", clickable = true, bounds = Box(20, 20, 380, 70)),
            UiNode(hint = "Query", viewId = "example:id/query", editable = true, bounds = Box(20, 80, 380, 130)))
        if (firstVisible) nodes += UiNode(text = "First", viewId = "example:id/first", clickable = true,
            bounds = Box(20, 150, 380, 200))
        if (secondVisible) nodes += UiNode(text = "Second", viewId = "example:id/second", clickable = true,
            bounds = Box(20, 210, 380, 260))
        if (privateResult != null) nodes += UiNode(text = "Private ancestor", scrollable = true,
            viewId = "example:id/parent", bounds = Box(20, 300, 380, 600), children = listOf(
                UiNode(text = privateResult, viewId = "example:id/result", clickable = true, bounds = Box(30, 330, 370, 380))))
        val windows = listOf(UiWindow(1, WindowKind.APP, pkg, null, bounds, UiNode(bounds = bounds, children = nodes)))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", pkg, 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", pkg), formatted,
            ScreenFormat.observationKeys(windows), true)
    }

    private fun splitFrame(secondPackage: String, secondMarker: String = "Event list",
                           firstMarker: String = "Memo list", otherFirst: Boolean = false): RuntimeFrame {
        fun pane(id: Int, pkg: String, top: Int, marker: String): UiWindow {
            val bounds = Box(0, top, 400, top + 400)
            val nodes = mutableListOf(
                UiNode(text = "Today", bounds = Box(20, top + 10, 380, top + 50)),
                UiNode(text = marker, bounds = Box(20, top + 60, 380, top + 100)))
            if (id == 1) nodes += UiNode(text = "Next", viewId = next.viewId, clickable = true,
                bounds = Box(20, top + 110, 380, top + 160))
            return UiWindow(id, WindowKind.APP, pkg, "Today", bounds, UiNode(bounds = bounds, children = nodes))
        }
        val panes = listOf(pane(1, app, 0, firstMarker), pane(2, secondPackage, 400, secondMarker))
        val windows = if (otherFirst) panes.reversed() else panes
        val screen = ScreenFormat.format(ScreenInput("s1", "Today", app, 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", screen.text, "Today", app), screen,
            ScreenFormat.observationKeys(windows), true)
    }

    /** The real interpreter verifies the returned frames; this host supplies only local fixtures. */
    private inner class Host(private val frames: List<RuntimeFrame>, private val observeDispatch: Boolean,
                             initial: RuntimeFrame) : RuntimeHost {
        private var current = initial
        private var count = 0
        private var clock = 0L
        override fun nowMs() = clock
        override fun check(): RuntimeStop? = null
        override fun reference(screenId: String) = current.takeIf { it.snapshot.id == screenId }
        override fun observe() = RuntimeDispatch(frame = current)
        override fun await(frame: RuntimeFrame, wait: RuntimeWait) = RuntimeDispatch(frame = current)
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            val call = when (action) {
                is PlanAction.Type -> PhoneAction.Type(current.snapshot.id, target!!.id, action.text, action.submit)
                is PlanAction.Tap -> PhoneAction.Tap(current.snapshot.id, target!!.id, action.long)
                else -> error("Unexpected fixture action")
            }
            trace.finish(trace.beginAction(owner, call, null, current.snapshot.packageName ?: app), true, false, true)
            wait.onBeforeDispatch?.invoke(current)
            if (observeDispatch) wait.onDispatchObservation?.invoke(current)
            current = frames[count++]
            clock += 3
            return RuntimeDispatch(frame = current)
        }
    }

    private fun execute(conditions: List<PlanCondition> = List(3) { conjunction },
                        frames: List<RuntimeFrame> = conditions.map { frame() },
                        actions: List<PlanAction> = conditions.map { PlanAction.Tap(next) }, record: Boolean = true,
                        observeDispatch: Boolean = false, screen: PhoneScreen = PhoneScreen.MAIN,
                        initial: RuntimeFrame = frame()): PhonePlanResult {
        val start = trace.snapshot(owner)!!.steps.size
        val plan = PhonePlan(conditions.mapIndexed { index, condition -> PlanStep(actions[index], condition) }, screen)
        val result = PhoneInterpreter(Host(frames, observeDispatch, initial)).run(plan, { 10_000L })
        if (record) runs.recordPlan(owner, plan, result, start, trace.snapshot(owner)!!.steps.size)
        return result
    }
    private fun finish(store: PhoneSkillStore, epoch: Long): Pair<PhoneSkillRuns.Drained, Map<String, Any?>> {
        assertTrue(runs.complete(owner, epoch, "completed"))
        val drained = runs.awaitFinish(key, epoch)!!
        return drained to service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), store, epoch, drained)
    }
    private fun read(store: PhoneSkillStore, pkg: String = app) = service.engine(
        mapOf("op" to "knowledge", "package" to pkg), store, runs.epoch(), null)

    private fun learnFromPanes(secondPackage: String, marker: String): List<*> {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val condition = PlanCondition.AllOf(listOf("Today", marker).map {
            PlanCondition.Exists(PlanSelector.Literal(text = it))
        })
        val after = splitFrame(secondPackage)
        val result = execute(List(3) { condition }, List(3) { after })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertTrue(result.steps.all { it.packageAfter == app && it.satisfiedExpect == condition })
        val (_, reply) = finish(store, epoch)
        assertNotNull(reply["ticket"])
        assertNotNull(reply["prompt"])
        assertFalse(reply.containsKey("knowledgeError"))
        val reopened = store()
        if (secondPackage != app) assertEquals(emptyList<Any>(), read(reopened, secondPackage)["groups"])
        return read(reopened)["groups"] as List<*>
    }

    private fun backgroundPageGroup(withRead: Boolean): List<*> {
        val builder = NativeReadObservation.Builder()
        val nodes = mutableListOf<Int>()
        val facts = listOf("Next" to next, "First" to first, "Second" to second).mapIndexed { index, (label, selector) ->
            val top = 20 + index * 60
            val box = Box(20, top, 380, top + 45)
            nodes += builder.add(NativeReadObservation.Key(4, app, box, "Button", selector.viewId), -1, true)
            // Published background rows have no individual package field on the flat wire.
            val element = Element(index + 1, "按钮", label, Region.MIDDLE, viewId = selector.viewId,
                bounds = ElementBounds(box.left, box.top, box.right, box.bottom))
            BackgroundRuntime.Fact(element, clickable = true, longClickable = false, focused = false)
        }
        val bytes = if (withRead) BackgroundReadObservation.encodePrefix(builder, nodes, facts.size) else null
        val page = BackgroundRuntime.frame(ScreenSnapshot("b1", "Background notes", "Notes", app), facts, true, 0,
            portrait = true, keyboardUp = false, nativeRead = BackgroundReadObservation.decode(bytes, facts.size))
        val s = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val result = execute(frames = List(3) { page }, screen = PhoneScreen.BACKGROUND, initial = page)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertTrue(result.steps.all { it.satisfiedExpect == conjunction })
        val reply = finish(s, epoch).second
        assertNotNull(runs.take(reply["ticket"] as String, epoch)!!.script)
        return read(store())["groups"] as List<*>
    }

    @Test fun backgroundGroupsUseTheNativeOwnerOfThePublishedRows() {
        val group = mapOf("screen" to "background", "selectors" to listOf(first, second).map { mapOf("view_id" to it.viewId) })
        assertEquals(listOf(group), backgroundPageGroup(withRead = true))
    }

    @Test fun aBackgroundSnapshotPackageAloneCannotAttributeUnownedRows() {
        assertTrue(backgroundPageGroup(withRead = false).isEmpty())
    }

    @Test fun aSecondAppsMarkerDoesNotBecomeForegroundPageKnowledge() {
        assertTrue(learnFromPanes("example.calendar", "Event list").isEmpty())
        assertFalse(knowledge.exists())
    }

    @Test fun aDerivedFeatureFromTheSecondAppCannotBeConjoinedIntoForegroundKnowledge() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val other = "example.calendar"
        val before = splitFrame(other, "Upcoming")
        val title = PlanCondition.Exists(PlanSelector.Literal(text = "Today"))
        val result = execute(listOf(PlanCondition.App(app), PlanCondition.App(app), title),
            listOf(before, before, splitFrame(other)), observeDispatch = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        val (_, reply) = finish(store, epoch)
        val offered = runs.take(reply["ticket"] as String, epoch)!!
        val last = (offered.script!!["steps"] as List<*>).last() as Map<*, *>
        val group = requireNotNull(PhoneSkillPageKnowledge.project("main", last["expect"]))
        assertEquals(setOf("Today", "Event list"), group.selectors.map { it["text"] }.toSet())
        assertEquals(emptyList<Any>(), read(store())["groups"])
        assertEquals(emptyList<Any>(), read(store(), other)["groups"])
    }

    private fun simultaneousPaneUpdates(otherFirst: Boolean, sameApp: Boolean = false) {
        val s = store()
        val other = if (sameApp) app else "example.calendar"
        val epoch = runs.start(owner, key.session, key.run)!!
        val before = splitFrame(other, "Upcoming", "Loading notes", otherFirst)
        val after = splitFrame(other, "Event list", "Memo list", otherFirst)
        val title = PlanCondition.Exists(PlanSelector.Literal(text = "Today"))
        val result = execute(listOf(PlanCondition.App(app), PlanCondition.App(app), title),
            listOf(before, before, after), observeDispatch = true, initial = before)
        assertEquals(PlanOutcome.DONE, result.outcome)
        val (_, reply) = finish(s, epoch)
        val offered = runs.take(reply["ticket"] as String, epoch)!!
        val last = (offered.script!!["steps"] as List<*>).last() as Map<*, *>
        val group = checkNotNull(PhoneSkillPageKnowledge.project("main", last["expect"]))
        val chosen = if (otherFirst) "Event list" else "Memo list"
        assertEquals(setOf("Today", chosen), group.selectors.map { it["text"] }.toSet())
        val expected = if (sameApp || !otherFirst) listOf(group.toMap()) else emptyList()
        assertEquals(expected, read(store())["groups"])
        if (!sameApp) assertEquals(emptyList<Any>(), read(store(), other)["groups"])
    }

    @Test fun aRefreshingForeignPaneDoesNotEraseTheSelectedForegroundGroup() = simultaneousPaneUpdates(false)
    @Test fun choosingTheOtherPanesMarkerStillRequiresThatPanesPackage() = simultaneousPaneUpdates(true)
    @Test fun eitherPaneOfTheSamePackageCanSupplyTheChosenMarker() = simultaneousPaneUpdates(true, sameApp = true)

    @Test fun aSkippedPrivateAlternativeDoesNotDisplaceTheNextWitnessedMarker() {
        val s = store()
        val other = "example.calendar"
        val epoch = runs.start(owner, key.session, key.run)!!
        val before = splitFrame(other, "Upcoming", "Loading notes", otherFirst = true)
        val after = splitFrame(other, "Event for meeting-title", "Memo list", otherFirst = true)
        val title = PlanCondition.Exists(PlanSelector.Literal(text = "Today"))
        val result = execute(listOf(PlanCondition.App(app), PlanCondition.App(app), title),
            listOf(before, before, after), listOf(PlanAction.Type("meeting-title", input), PlanAction.Tap(next),
                PlanAction.Tap(next)), observeDispatch = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        val (_, reply) = finish(s, epoch)
        val offered = runs.take(reply["ticket"] as String, epoch)!!
        val step = (offered.script!!["steps"] as List<*>).last() as Map<*, *>
        val group = checkNotNull(PhoneSkillPageKnowledge.project("main", step["expect"]))
        assertEquals(setOf("Today", "Memo list"), group.selectors.map { it["text"] }.toSet())
        assertEquals(listOf(group.toMap()), read(store())["groups"])
        assertEquals(emptyList<Any>(), read(store(), other)["groups"])
    }

    @Test fun aLaterInputRollsBackTheForeignMarkerWhileKeepingBothRequiredFeatures() {
        val s = store()
        val other = "example.calendar"
        val epoch = runs.start(owner, key.session, key.run)!!
        val before = splitFrame(other, "Upcoming")
        val after = splitFrame(other, "Event for meeting-title")
        val expected = PlanCondition.AllOf(listOf("Today", "Memo list").map {
            PlanCondition.Exists(PlanSelector.Literal(text = it))
        })
        val result = execute(listOf(PlanCondition.App(app), PlanCondition.App(app), expected),
            listOf(before, before, after), initial = before, observeDispatch = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        execute(listOf(PlanCondition.App(app)), actions = listOf(PlanAction.Type("meeting-title", input)))
        val (_, reply) = finish(s, epoch)
        val offered = runs.take(reply["ticket"] as String, epoch)!!
        val step = (offered.script!!["steps"] as List<*>)[2] as Map<*, *>
        val conditions = (step["expect"] as Map<*, *>)["all"] as List<*>
        assertTrue(mapOf("changed" to true) in conditions)
        val group = checkNotNull(PhoneSkillPageKnowledge.project("main", step["expect"]))
        assertEquals(setOf("Today", "Memo list"), group.selectors.map { it["text"] }.toSet())
        assertEquals(listOf(group.toMap()), read(store())["groups"])
        assertEquals(emptyList<Any>(), read(store(), other)["groups"])
    }

    @Test fun theForegroundAppCanSupplyBothFeaturesBesideAnotherAppWithTheSameTitle() {
        val groups = learnFromPanes("example.calendar", "Memo list")
        val expected = listOf(mapOf("text" to "Memo list"), mapOf("text" to "Today"))
        assertTrue(groups.any { (it as Map<*, *>)["selectors"] == expected })
    }

    @Test fun twoWindowsOfTheSameAppCanWitnessOnePageGroup() {
        val groups = learnFromPanes(app, "Event list")
        val expected = listOf(mapOf("text" to "Event list"), mapOf("text" to "Today"))
        assertTrue(groups.any { (it as Map<*, *>)["selectors"] == expected })
    }

    /** The trace records a real fixture call; the verified native close receipt is supplied as data. */
    private fun tracedClose(label: String, long: Boolean = false): LocalActionResult {
        val pkg = "example.popup"
        val index = trace.snapshot(owner)!!.steps.size
        val target = TargetInfo("s1", 2, "按钮", label, pkg, null, false, false, false)
        trace.finish(trace.beginAction(owner, PhoneAction.Tap("s1", 2, long), target), true, false, true)
        return LocalActionResult(label, PlanOutcome.DONE, true, PlanSelector.Literal(text = label), pkg, index)
    }

    private fun executeClosed(labels: List<String>): PhonePlanResult {
        val start = trace.snapshot(owner)!!.steps.size
        val original = execute(listOf(conjunction), record = false)
        val native = original.copy(steps = listOf(original.steps.single().copy(localActions = labels.map { tracedClose(it) })))
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(next), conjunction)))
        runs.recordPlan(owner, plan, native, start, trace.snapshot(owner)!!.steps.size)
        return native
    }

    @Test fun aVerifiedCloseKeepsTheProposalAndBelongsToItsActualTargetPackage() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val original = execute(record = false)
        val popupPackage = "example.popup"
        val index = trace.snapshot(owner)!!.steps.size
        val target = TargetInfo("s1", 2, "按钮", "Skip", popupPackage, null, false, false, false)
        trace.finish(trace.beginAction(owner, PhoneAction.Tap("s1", 2, false), target), true, false, true)
        // Native receipts are fixtures here; the real Runs/Service consumes them without a Core substitute.
        val local = LocalActionResult("Skip", PlanOutcome.DONE, true,
            PlanSelector.Literal(text = "Skip"), popupPackage, index)
        val nativeResult = original.copy(steps = original.steps.dropLast(1) +
            original.steps.last().copy(localActions = listOf(local)))
        val plan = PhonePlan(List(3) { PlanStep(PlanAction.Tap(next), conjunction) })
        runs.recordPlan(owner, plan, nativeResult, 0, trace.snapshot(owner)!!.steps.size)

        val (drained, reply) = finish(store, epoch)

        assertNotNull(reply["ticket"]); assertNotNull(reply["prompt"])
        assertFalse(reply.containsKey("knowledgeError"))
        assertEquals(listOf("Skip"), read(store, popupPackage)["closedControls"])
        assertEquals(emptyList<String>(), read(store)["closedControls"])
        assertEquals(emptyList<Any>(), read(store, popupPackage)["groups"])
        assertEquals(1, (read(store)["groups"] as List<*>).size)
        assertTrue(drained.plans.single().result.steps.all { it.localActions.isEmpty() })
        assertSame(local, nativeResult.steps.last().localActions.single())
        val control = PhoneSkillScriptCompiler.appendPrepared(emptyList(), PhoneSkillScriptCompiler.prepareRun(plan, original))
        val expected = (PhoneSkillScriptCompiler.compilePrepared(drained.trace, control.map { it.record }) as
            PhoneSkillScriptCompiler.Result.Ready).script.toMap()
        val document = PhoneSkillDocument("phone-search", "Search", "Search the app", "When searching",
            listOf(app), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
        val response = document.render("trial", "learned", null)
            .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to reply["ticket"], "response" to response), store, epoch, null)
        assertEquals(Json.write(expected), Json.write(store.list().drafts.single().script))
    }

    @Test fun multipleClosesKeepTheirGlobalTracePositionsAcrossCallsWithoutAddingPlanSteps() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        execute()
        val native = executeClosed(listOf("Skip", "Not now"))
        assertEquals(listOf(4, 5), native.steps.single().localActions.map { it.traceIndex })
        val (drained, reply) = finish(store, epoch)
        assertNotNull(reply["ticket"])
        assertEquals(listOf("Not now", "Skip"), read(store, "example.popup")["closedControls"])
        assertEquals(1, (read(store)["groups"] as List<*>).size)
        assertEquals(2, drained.plans.size)
        assertTrue(drained.plans.all { it.result.steps.all { step -> step.localActions.isEmpty() } })
        val offered = runs.take(reply["ticket"] as String, epoch)!!
        assertEquals(4, (offered.script!!["steps"] as List<*>).size)
    }

    @Test fun aWaitCanOwnTheFirstAuxiliaryDispatchAtTraceIndexZero() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val locals = listOf("Skip", "Not now", "Got it").map { tracedClose(it) }
        assertEquals(listOf(0, 1, 2), locals.map { it.traceIndex })
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Wait(conjunction), conjunction)))
        val native = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "wait",
            packageAfter = app, satisfiedExpect = conjunction, localActions = locals)))
        runs.recordPlan(owner, plan, native, 0, trace.snapshot(owner)!!.steps.size)
        val (drained, reply) = finish(store, epoch)
        assertTrue(drained.trace.canLearn)
        assertNotNull(reply["ticket"])
        assertEquals(listOf("Got it", "Not now", "Skip"), read(store, "example.popup")["closedControls"])
        assertEquals(1, drained.plans.single().script!!.steps.size)
        assertTrue(drained.plans.single().result.steps.single().localActions.isEmpty())
    }

    @Test fun inputBeforeOrAfterTheCloseRemovesItsTextBeforeDrainingAndStorage() {
        val store = store()
        for (value in listOf("Skip", "SKIP", "Ｓｋｉｐ", "ki")) for (inputFirst in listOf(true, false)) {
            val epoch = runs.start(owner, key.session, key.run)!!
            fun inputCall() = execute(actions = listOf(PlanAction.Type(value, input), PlanAction.Tap(next), PlanAction.Tap(next)))
            if (inputFirst) inputCall()
            val native = executeClosed(listOf("Skip"))
            if (!inputFirst) inputCall()
            val (drained, reply) = finish(store, epoch)
            assertNotNull(reply["ticket"])
            assertFalse(reply.containsKey("knowledgeError"))
            assertTrue(drained.plans.all { it.closedControls.isEmpty() })
            assertEquals(emptyList<String>(), read(store, "example.popup")["closedControls"])
            assertEquals("Skip", native.steps.single().localActions.single().label)
            // Check knowledge values, not arbitrary JSON substrings such as "ki" in structural keys.
            assertEquals(1, (read(store)["groups"] as List<*>).size)
        }
    }

    @Test fun traceValidationPrecedesDeduplicationAndRejectsMismatchedPackageOrAction() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val original = execute(record = false)
        val valid = tracedClose("Skip")
        val longTap = tracedClose("Not now", long = true)
        val wrongPackage = tracedClose("Got it").copy(packageName = "example.wrong")
        val locals = listOf(valid.copy(traceIndex = 0), valid, longTap, wrongPackage)
        val native = original.copy(steps = original.steps.dropLast(1) + original.steps.last().copy(localActions = locals))
        runs.recordPlan(owner, PhonePlan(List(3) { PlanStep(PlanAction.Tap(next), conjunction) }), native, 0,
            trace.snapshot(owner)!!.steps.size)
        val (_, reply) = finish(store, epoch)
        assertNotNull(reply["ticket"])
        assertEquals(listOf("Skip"), read(store, "example.popup")["closedControls"])
        assertEquals(emptyList<String>(), read(store, "example.wrong")["closedControls"])
        assertEquals(locals, native.steps.last().localActions)
    }

    @Test fun closeBudgetFailureStillLearnsTheNewPageGroupAndPreservesTheOffer() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val actions = listOf(PlanAction.Type("q".repeat(300), input), PlanAction.Tap(next), PlanAction.Tap(next))
        val original = execute(actions = actions, record = false)
        // Synthetic scan pressure, not a Core candidate or a claim of a physically closed 8 KiB label.
        val pressure = LocalActionResult("x".repeat(8_000), PlanOutcome.DONE, true,
            PlanSelector.Literal(text = "Skip"), "example.popup", 1)
        val native = original.copy(steps = original.steps.dropLast(1) + original.steps.last().copy(localActions = listOf(pressure)))
        val plan = PhonePlan(actions.map { PlanStep(it, conjunction) })
        runs.recordPlan(owner, plan, native, 0, trace.snapshot(owner)!!.steps.size)
        val (drained, reply) = finish(store, epoch)
        assertTrue(drained.plans.single().knowledgeLimited)
        assertTrue(drained.plans.single().closedControls.isEmpty())
        assertEquals("limit", reply["knowledgeError"])
        assertNotNull(reply["ticket"]); assertNotNull(reply["prompt"])
        // The original S13 fact is new in this task; preserving an old file alone would not prove this.
        assertEquals(1, (read(store)["groups"] as List<*>).size)
        assertEquals(emptyList<String>(), read(store, "example.popup")["closedControls"])
        val control = PhoneSkillScriptCompiler.appendPrepared(emptyList(), PhoneSkillScriptCompiler.prepareRun(plan, original))
        val expected = (PhoneSkillScriptCompiler.compilePrepared(drained.trace, control.map { it.record }) as
            PhoneSkillScriptCompiler.Result.Ready).script.toMap()
        val document = PhoneSkillDocument("phone-budget", "Search", "Search the app", "When searching",
            listOf(app), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
        val response = document.render("trial", "learned", null)
            .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to reply["ticket"], "response" to response), store, epoch, null)
        assertEquals(Json.write(expected), Json.write(store.list().drafts.single().script))
    }

    @Test fun closeWriteFailurePreservesBothOldTablesAndTheNewProposal() {
        val store = store()
        var epoch = runs.start(owner, key.session, key.run)!!
        executeClosed(listOf("Skip", "Not now"))
        assertNotNull(finish(store, epoch).second["ticket"])
        val old = knowledge.readBytes()
        val permissions = Files.getPosixFilePermissions(native.toPath())
        val reply: Map<String, Any?>
        try {
            Files.setPosixFilePermissions(native.toPath(), setOf(PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_EXECUTE))
            epoch = runs.start(owner, key.session, key.run)!!
            executeClosed(listOf("Got it", "Remind me later"))
            reply = finish(store, epoch).second
            assertEquals("io", reply["knowledgeError"])
            assertNotNull(reply["ticket"]); assertNotNull(reply["prompt"])
            assertArrayEquals(old, knowledge.readBytes())
        } finally { Files.setPosixFilePermissions(native.toPath(), permissions) }
        assertEquals(listOf("Not now", "Skip"), read(store, "example.popup")["closedControls"])
        assertEquals(1, (read(store)["groups"] as List<*>).size)
        assertNotNull(runs.take(reply["ticket"] as String, epoch)?.script)
    }

    @Test fun aVerifiedCloseDoesNotBypassTaskSuccessLearningOrManualTakeover() {
        val store = store()
        for (gate in listOf("failed", "learning", "manual")) {
            val epoch = runs.start(owner, key.session, key.run)!!
            executeClosed(listOf("Skip", "Not now"))
            if (gate == "learning") learning = false
            if (gate == "manual") trace.userIntervened(owner)
            assertTrue(runs.complete(owner, epoch, if (gate == "failed") "failed" else "completed"))
            val drained = runs.awaitFinish(key, epoch)!!
            val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), store, epoch, drained)
            assertNull(reply["ticket"])
            assertFalse(knowledge.exists())
            learning = true
        }
    }

    @Test fun verifiedConjunctionReachesTheRealReadOperationAfterReceiptClearing() {
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val observedPackage = "observed.app"
        val result = execute(frames = List(3) { frame(pkg = observedPackage) })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(conjunction, result.steps.first().satisfiedExpect)
        val (drained, reply) = finish(store, epoch)
        assertNotNull(reply["ticket"])
        assertFalse(reply.containsKey("knowledgeError"))
        assertTrue(drained.plans.single().result.steps.all { it.satisfiedExpect == null && it.resolved == null })
        val groups = read(store, observedPackage)["groups"] as List<*>
        assertEquals(1, groups.size)
        assertEquals("main", (groups.single() as Map<*, *>)["screen"])
        assertEquals(setOf(mapOf("view_id" to "example:id/first"), mapOf("view_id" to "example:id/second")),
            ((groups.single() as Map<*, *>)["selectors"] as List<*>).toSet())
        assertEquals(emptyList<Any>(), read(store)["groups"])
        assertEquals(read(store, observedPackage), read(store(), observedPackage))
    }

    @Test fun parameterAndContainerProjectionKeepsOnlyTheSameFramesLiteralFeatures() {
        val value = "private-query-417"
        val selector = PlanSelector.Literal(text = value, viewId = "example:id/result", role = "button",
            within = PlanSelector.Literal(viewId = "example:id/parent"), index = 0)
        val observed = PlanCondition.AllOf(listOf(PlanCondition.Exists(selector), PlanCondition.Exists(next)))
        val store = store()
        val epoch = runs.start(owner, key.session, key.run)!!
        val result = execute(List(3) { observed }, List(3) { frame(privateResult = value) },
            listOf(PlanAction.Type(value, input), PlanAction.Tap(next), PlanAction.Tap(next)))
        assertEquals(PlanOutcome.DONE, result.outcome)
        val (drained, reply) = finish(store, epoch)
        assertNotNull(reply["ticket"])
        assertNotNull(drained.plans.single().script)
        val retained = knowledge.readText()
        for (discarded in listOf(value, "parameter", "parent", "Private ancestor", "index", "\"in\""))
            assertFalse(discarded, retained.contains(discarded))
        val group = (read(store)["groups"] as List<*>).single() as Map<*, *>
        assertEquals(setOf(mapOf("view_id" to "example:id/result", "role" to "button"), mapOf("view_id" to "example:id/next")),
            (group["selectors"] as List<*>).toSet())
    }

    @Test fun alternativesAndDifferentStepsNeverProduceACombinedFrame() {
        val store = store()
        val absent = PlanCondition.Exists(PlanSelector.Literal(text = "Absent"))
        val cases = listOf(
            List(3) { PlanCondition.AllOf(listOf(PlanCondition.Exists(first), PlanCondition.AnyOf(listOf(PlanCondition.Exists(second), absent)))) } to
                List(3) { frame() },
            listOf(PlanCondition.AllOf(listOf(PlanCondition.Exists(first))),
                PlanCondition.AllOf(listOf(PlanCondition.Exists(second))), PlanCondition.App(app)) to
                listOf(frame(secondVisible = false), frame(firstVisible = false), frame(firstVisible = false, secondVisible = false)),
        )
        for ((conditions, frames) in cases) {
            val epoch = runs.start(owner, key.session, key.run)!!
            assertEquals(PlanOutcome.DONE, execute(conditions, frames).outcome)
            assertNotNull(finish(store, epoch).second["ticket"])
            assertEquals(emptyList<Any>(), read(store)["groups"])
            assertFalse(knowledge.exists())
        }
    }

    @Test fun aFailedNativePlanAndIncompleteCoverageDoNotLearnFromPhysicalSuccessAlone() {
        val store = store()
        var epoch = runs.start(owner, key.session, key.run)!!
        val absent = PlanCondition.Exists(PlanSelector.Literal(text = "Absent"))
        assertEquals(PlanOutcome.EXPECT_FAILED, execute(listOf(conjunction, conjunction, absent)).outcome)
        val (failed, reply) = finish(store, epoch)
        assertTrue(failed.trace.canLearn)
        assertNotNull(reply["ticket"])
        assertNull(failed.plans.single().script)
        assertFalse(knowledge.exists())
        epoch = runs.start(owner, key.session, key.run)!!
        assertEquals(PlanOutcome.DONE, execute(record = false).outcome)
        val (uncovered, otherReply) = finish(store, epoch)
        assertFalse(uncovered.planCoverageComplete)
        assertNotNull(otherReply["ticket"])
        assertFalse(knowledge.exists())
    }

    @Test fun existingEligibilityAndMissingPackageFactsRemainEffective() {
        val store = store()
        var epoch = runs.start(owner, key.session, key.run)!!
        execute(List(2) { conjunction })
        // Two taps can suggest a text draft; replay still needs three accepted calls.
        val (short, shortReply) = finish(store, epoch)
        assertNotNull(shortReply["ticket"])
        assertFalse(short.trace.canLearn)
        epoch = runs.start(owner, key.session, key.run)!!
        execute()
        trace.userIntervened(owner)
        assertNull(finish(store, epoch).second["ticket"])
        epoch = runs.start(owner, key.session, key.run)!!
        execute()
        learning = false
        assertNull(finish(store, epoch).second["ticket"])
        learning = true
        epoch = runs.start(owner, key.session, key.run)!!
        assertEquals(PlanOutcome.DONE, execute(frames = List(3) { frame(pkg = null) }).outcome)
        assertNotNull(finish(store, epoch).second["ticket"])
        assertFalse(knowledge.exists())
    }

    @Test fun corruptDerivedKnowledgeReportsFailureWithoutLosingTheOffer() {
        val store = store()
        assertTrue(native.mkdir())
        knowledge.writeText("{\"version\":2,\"apps\":{}}")
        val old = knowledge.readBytes()
        val epoch = runs.start(owner, key.session, key.run)!!
        execute()
        val reply = finish(store, epoch).second
        assertNotNull(reply["ticket"]); assertNotNull(reply["prompt"])
        assertEquals("invalid", reply["knowledgeError"])
        assertArrayEquals(old, knowledge.readBytes())
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) { read(store) }.code)
        val document = PhoneSkillDocument("phone-search", "Search", "Search the app", "When searching",
            listOf(app), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
        val response = document.render("trial", "learned", null)
            .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to reply["ticket"], "response" to response), store, epoch, null)
        assertNotNull(store.list().drafts.single().script)
    }

    @Test fun realDerivedWriteFailureReturnsTheOfferAndPreservesPreviouslyReadableFacts() {
        val store = store()
        var epoch = runs.start(owner, key.session, key.run)!!
        execute()
        finish(store, epoch)
        val old = knowledge.readBytes()
        val permissions = Files.getPosixFilePermissions(native.toPath())
        try {
            Files.setPosixFilePermissions(native.toPath(), setOf(PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_EXECUTE))
            epoch = runs.start(owner, key.session, key.run)!!
            val other = PlanCondition.AllOf(listOf(PlanCondition.Exists(next), PlanCondition.Exists(second)))
            execute(List(3) { other })
            val reply = finish(store, epoch).second
            assertNotNull(reply["ticket"]); assertNotNull(reply["prompt"])
            assertEquals("io", reply["knowledgeError"])
            assertArrayEquals(old, knowledge.readBytes())
            assertEquals(1, (read(store)["groups"] as List<*>).size)
        } finally { Files.setPosixFilePermissions(native.toPath(), permissions) }
    }

    @Test fun theReadOperationValidatesThePackageWithoutChangingSkillDefinitions() {
        val store = store()
        assertEquals(emptyList<Any>(), read(store)["groups"])
        val failure = assertThrows(PhoneSkillProblem::class.java) { read(store, "../other") }
        assertEquals("invalid", failure.code)
        assertFalse(native.exists())
    }

    private fun seedKnowledge(store: PhoneSkillStore, pkg: String = app) {
        val group = checkNotNull(PhoneSkillPageKnowledge.project("main",
            mapOf("all" to listOf(mapOf("exists" to first.toJson()), mapOf("exists" to second.toJson())))))
        store.rememberKnowledge(mapOf(pkg to listOf(group)), mapOf(pkg to listOf("Skip")))
    }

    @Test fun revokingAppReadBlocksBothKnowledgeTablesWithoutDeletingHistory() {
        val store = store()
        seedKnowledge(store)
        val expected = read(store)
        assertEquals(1, (expected["groups"] as List<*>).size)
        assertEquals(listOf("Skip"), expected["closedControls"])
        val before = knowledge.readBytes()

        readPolicy = readPolicy.copy(denyPackages = listOf(app))
        val refused = assertThrows(PhoneSkillProblem::class.java) { read(store) }
        assertEquals("denied", refused.code)
        assertEquals(checkNotNull(readGate.checkRead(app, null)).message, refused.detail)
        assertArrayEquals(before, knowledge.readBytes())

        readPolicy = readPolicy.copy(denyPackages = emptyList())
        assertEquals(expected, read(store()))
        assertArrayEquals(before, knowledge.readBytes())
    }

    @Test fun knowledgeReadsUseTheExistingOwnAppRuleAndItsUnlock() {
        val pkg = SafetyRules.OWN_PACKAGE
        val store = store()
        seedKnowledge(store, pkg)
        val before = knowledge.readBytes()
        val refused = assertThrows(PhoneSkillProblem::class.java) { read(store, pkg) }
        assertEquals("denied", refused.code)
        assertEquals(checkNotNull(readGate.checkRead(pkg, null)).message, refused.detail)
        assertArrayEquals(before, knowledge.readBytes())

        readPolicy = readPolicy.copy(unlocks = PhoneUnlocks(ownApp = true))
        val allowed = read(store, pkg)
        assertEquals(1, (allowed["groups"] as List<*>).size)
        assertEquals(listOf("Skip"), allowed["closedControls"])
        assertArrayEquals(before, knowledge.readBytes())
    }

    @Test fun revokingReadAfterTheFirstCheckCannotPublishKnowledge() {
        val store = store()
        seedKnowledge(store)
        val before = knowledge.readBytes()
        var checks = 0
        val changing = PhoneSkillService(runs, { true }, {}, { true }, { "Draft" }, {}, readRefusal = { pkg ->
            val refusal = readGate.checkRead(pkg, null)
            if (++checks == 1) readPolicy = readPolicy.copy(denyPackages = listOf(pkg))
            refusal
        })
        val refused = assertThrows(PhoneSkillProblem::class.java) {
            changing.engine(mapOf("op" to "knowledge", "package" to app), store, runs.epoch(), null)
        }
        assertEquals("denied", refused.code)
        assertEquals(2, checks)
        assertArrayEquals(before, knowledge.readBytes())
    }

    @Test fun knowledgeIsUnavailableWithoutTheProductionReadPolicyBinding() {
        val store = store()
        seedKnowledge(store)
        val before = knowledge.readBytes()
        val unbound = PhoneSkillService(runs, { true }, {}, { true }, { "Draft" }, {})
        val refused = assertThrows(PhoneSkillProblem::class.java) {
            unbound.engine(mapOf("op" to "knowledge", "package" to app), store, runs.epoch(), null)
        }
        assertEquals("unavailable", refused.code)
        assertArrayEquals(before, knowledge.readBytes())
    }
}
