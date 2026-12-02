package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyGate
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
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

    /** The real interpreter verifies the returned frames; this host supplies only local fixtures. */
    private inner class Host(private val frames: List<RuntimeFrame>) : RuntimeHost {
        private var current = frame()
        private var count = 0
        private var clock = 0L
        override fun nowMs() = clock
        override fun check(): RuntimeStop? = null
        override fun reference(screenId: String) = current.takeIf { it.snapshot.id == screenId }
        override fun observe() = RuntimeDispatch(frame = current)
        override fun await(frame: RuntimeFrame, wait: RuntimeWait) = RuntimeDispatch(frame = current)
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            val call = when (action) {
                is PlanAction.Type -> PhoneAction.Type("s1", target!!.id, action.text, action.submit)
                is PlanAction.Tap -> PhoneAction.Tap("s1", target!!.id, action.long)
                else -> error("Unexpected fixture action")
            }
            trace.finish(trace.beginAction(owner, call, null, current.snapshot.packageName ?: app), true, false, true)
            wait.onBeforeDispatch?.invoke(current)
            current = frames[count++]
            clock += 3
            return RuntimeDispatch(frame = current)
        }
    }

    private fun execute(conditions: List<PlanCondition> = List(3) { conjunction },
                        frames: List<RuntimeFrame> = conditions.map { frame() },
                        actions: List<PlanAction> = conditions.map { PlanAction.Tap(next) }, record: Boolean = true): PhonePlanResult {
        val start = trace.snapshot(owner)!!.steps.size
        val plan = PhonePlan(conditions.mapIndexed { index, condition -> PlanStep(actions[index], condition) })
        val result = PhoneInterpreter(Host(frames)).run(plan, { 10_000L })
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
        assertTrue(finish(store, epoch).second.isEmpty())
        epoch = runs.start(owner, key.session, key.run)!!
        execute()
        trace.userIntervened(owner)
        assertTrue(finish(store, epoch).second.isEmpty())
        epoch = runs.start(owner, key.session, key.run)!!
        execute()
        learning = false
        assertTrue(finish(store, epoch).second.isEmpty())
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
        val expect = mapOf("all" to listOf(
            mapOf("exists" to first.toJson()), mapOf("exists" to second.toJson())))
        val group = checkNotNull(PhoneSkillPageKnowledge.project("main", expect))
        store.rememberKnowledge(mapOf(pkg to listOf(group)))
    }

    @Test fun revokingAppReadBlocksSavedPageKnowledgeWithoutDeletingHistory() {
        val store = store()
        seedKnowledge(store)
        val expected = read(store)
        assertEquals(1, expected["version"])
        assertEquals(1, (expected["groups"] as List<*>).size)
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
        assertEquals(1, allowed["version"])
        assertEquals(1, (allowed["groups"] as List<*>).size)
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
