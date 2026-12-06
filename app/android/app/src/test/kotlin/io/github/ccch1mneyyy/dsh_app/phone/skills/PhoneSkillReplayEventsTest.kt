package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real training, approval, replay and settlement; only device frames and draft prose are supplied. */
class PhoneSkillReplayEventsTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun aGeneratedScriptReportsPromotionOnceAcrossSuccessfulReplays() {
        checkEvents(listOf(PlanOutcome.DONE, PlanOutcome.DONE),
            listOf("active", "active"), mapOf(0 to "promoted"))
    }

    @Test fun aGeneratedScriptReportsSuspensionFromTheActualFailingTask() {
        checkEvents(listOf(PlanOutcome.DONE, PlanOutcome.EXPECT_FAILED, PlanOutcome.EXPECT_FAILED, PlanOutcome.EXPECT_FAILED),
            listOf("active", "active", "active", "suspended"), mapOf(0 to "promoted", 3 to "suspended"))
    }

    private fun checkEvents(outcomes: List<PlanOutcome>, states: List<String>, changes: Map<Int, String>) {
        val root = folder.newFolder("rootfs")
        File(root, "root/.dsh").mkdirs()
        val privateDir = folder.newFolder("native")
        fun store() = PhoneSkillStore(root, privateDir, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
        val source = store()
        assertTrue(source.list().skills.isEmpty())
        val ids = listOf("start", "next", "result", "complete", "unavailable").map {
            "${DeviceFrame.PACKAGE}:id/$it"
        }
        fun frame(page: Int): DeviceFrame {
            val label = listOf("Start", "Next", "Open result", "Complete", "Unavailable")[page]
            val control = UiNode(ref = 1, className = "android.widget.Button", text = label,
                viewId = ids[page], bounds = Box(0, 20, 300, 80), clickable = page < 3)
            val context = listOf("Catalog", "Suggestions", "Help", "Recent items").mapIndexed { index, text ->
                UiNode(ref = index + 2, className = "android.widget.TextView", text = text,
                    bounds = Box(0, 120 + index * 50, 300, 160 + index * 50))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(control) + context))))
        }
        fun success() = (0..2).map { page ->
            DeviceTransition(PhoneToolCatalog.TAP, ids[page], frame(page + 1), readyMs = 0, eventsMs = listOf(0))
        }
        val transitions = success() + outcomes.flatMap { outcome ->
            if (outcome == PlanOutcome.DONE) success()
            else listOf(DeviceTransition(PhoneToolCatalog.TAP, ids[0], frame(4), readyMs = 0, eventsMs = listOf(0)))
        }
        val scenario = BenchmarkScenario("skill-state-events", frame(0), transitions, emptyList())
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val trace = PhoneTaskTrace()
            val runs = PhoneSkillRuns(trace)
            val events = mutableListOf<Map<String, Any?>>()
            val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, events::add)
            PhoneSkillPlanResolverTest.Worker(source).use { worker ->
                val environment = object : PhoneEnv by fixture.env {
                    override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                                                  onPrepared: (PhonePlan) -> Unit): Either<String, PhonePlan> =
                        PhoneSkillPlanResolver.resolve(name, params, owner, runs, worker,
                            currentApps = { emptyList() }, onStateChange = service::publishOutcome, onPrepared = onPrepared)
                    override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                               traceStart: Int?, traceEnd: Int?) =
                        runs.recordPlan(owner, plan, result, traceStart, traceEnd)
                }
                val core = PhoneCore(environment, fixture.tasks, ActionLog(clock = { fixture.clock.now }),
                    fixture.worker, skillTrace = trace)
                fun <T> onWorker(work: () -> T): T {
                    val future = CompletableFuture<T>()
                    worker.complete { current ->
                        try { check(current); future.complete(work()) }
                        catch (failure: Throwable) { future.completeExceptionally(failure) }
                    }
                    return future.get(5, TimeUnit.SECONDS)
                }
                fun start(run: String): Pair<PhoneTasks.Owner, PhoneSkillRuns.Key> {
                    val owner = (fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
                    val key = PhoneSkillRuns.Key("event-chat", run)
                    assertEquals(runs.epoch(), checkNotNull(runs.start(owner, key.session, key.run)))
                    return owner to key
                }
                fun drain(owner: PhoneTasks.Owner, key: PhoneSkillRuns.Key): PhoneSkillRuns.Drained {
                    worker.drained()
                    assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                    assertTrue(runs.complete(owner, runs.epoch(), "completed"))
                    assertTrue(fixture.tasks.finish(owner.taskId))
                    val drained = checkNotNull(runs.awaitFinish(key, runs.epoch()))
                    assertEquals(PhoneSkillOrigin(key.session, owner.taskId), drained.from)
                    assertNull(runs.awaitFinish(key, runs.epoch()))
                    return drained
                }
                fun finish(drained: PhoneSkillRuns.Drained) = onWorker {
                    service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
                        source, runs.epoch(), drained)
                }
                fun deviceCost() = listOf(fixture.driver.actions.toLong(), fixture.driver.screenReads.toLong(),
                    fixture.driver.captureNodes, fixture.clock.now, fixture.clock.waitMs)

                val (trainingOwner, trainingKey) = start("training")
                val trained = core.call(PhoneToolCatalog.RUN, mapOf("steps" to (0..2).map { page ->
                    mapOf("do" to "tap", "on" to mapOf("view_id" to ids[page]),
                        "expect" to mapOf("exists" to mapOf("view_id" to ids[page + 1])))
                }), trainingOwner)
                assertEquals(trained.text, PlanOutcome.DONE, trained.nativePlanResult?.outcome)
                assertEquals(3, fixture.driver.actions)
                val training = drain(trainingOwner, trainingKey)
                assertTrue(training.trace.canLearn)
                assertTrue(training.planCoverageComplete)
                assertFalse(training.replayOnly)
                assertNull(training.plans.single().rejection)
                val cost = deviceCost()
                val ticket = finish(training)["ticket"] as String
                val document = PhoneSkillDocument("phone-event-catalog", "Browse catalog", "Open the catalog result",
                    "When browsing the catalog", listOf(DeviceFrame.PACKAGE),
                    PhoneSkillDocument.englishHeadings.mapValues { "Open the catalog and check the complete result." }, true)
                val response = document.render("trial", "learned", null)
                    .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
                onWorker { service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to response),
                    source, runs.epoch(), null) }
                val draft = store().list().drafts.single()
                assertNotNull(draft.script)
                assertEquals(3, PhoneSkillScript.parse(checkNotNull(draft.script)).steps.size)
                assertTrue(PhoneSkillScript.parse(checkNotNull(draft.script)).parameters.isEmpty())
                assertEquals("skillDraft", events.single()["type"])
                onWorker { service.ui("skills.accept", mapOf("draftId" to draft.id), source) }
                val approved = store().get(document.name)
                assertEquals("trial", approved.status.state)
                assertEquals(0L, approved.status.uses)
                assertTrue(store().list().drafts.isEmpty())
                assertEquals(cost, deviceCost())
                events.clear()

                val expectedEvents = mutableListOf<Map<String, Any?>>()
                val actualStates = mutableListOf<String>()
                val owners = mutableSetOf(trainingOwner.taskId)
                for ((index, outcome) in outcomes.withIndex()) {
                    fixture.driver.afterUser(frame(0))
                    val (owner, key) = start("replay-$index")
                    assertTrue(owners.add(owner.taskId))
                    val beforeActions = fixture.driver.actions
                    val replayed = core.call(PhoneToolCatalog.RUN, mapOf("skill" to document.name), owner)
                    assertEquals(replayed.text, outcome, replayed.nativePlanResult?.outcome)
                    assertEquals(if (outcome == PlanOutcome.DONE) 3 else 1, fixture.driver.actions - beforeActions)
                    val completed = drain(owner, key)
                    assertTrue(completed.replayOnly)
                    assertFalse(completed.hasNaturalUse)
                    val beforeFinish = store().get(document.name)
                    assertEquals(states[index], beforeFinish.status.state)
                    assertEquals((index + 1).toLong(), beforeFinish.status.uses)
                    val replayCost = deviceCost()
                    assertEquals(mapOf("draftSkipped" to "replayOnly"), finish(completed))
                    assertEquals(replayCost, deviceCost())
                    val reopened = store().get(document.name)
                    assertEquals(beforeFinish.status, reopened.status)
                    assertEquals(approved.script, reopened.script)
                    assertEquals(approved.readFingerprint, reopened.readFingerprint)
                    assertTrue(store().list().drafts.isEmpty())
                    actualStates += reopened.status.state
                    changes[index]?.let { change -> expectedEvents += mapOf(
                        "type" to "skillOutcome", "name" to document.name, "display" to approved.document.display,
                        "state" to states[index], "change" to change, "from" to completed.from.toMap()) }
                }
                fixture.driver.assertFinished()
                assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                assertEquals("Committed states=$actualStates; each replay scored once before finish",
                    expectedEvents, events)
            }
        }
    }
}
