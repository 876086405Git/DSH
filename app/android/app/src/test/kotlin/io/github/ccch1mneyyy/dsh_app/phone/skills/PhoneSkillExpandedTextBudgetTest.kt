package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class PhoneSkillExpandedTextBudgetTest {
    @get:Rule val temp = TemporaryFolder()

    /** Captures and accepted native writes are fixtures; the interpreter creates the conditions. */
    private class InputHost(private val owner: PhoneTasks.Owner, private val trace: PhoneTaskTrace) : RuntimeHost {
        private var sequence = 0
        private var clock = 1_000L
        var actions = 0
            private set
        private fun capture(value: String): RuntimeFrame {
            val id = "s${++sequence}"
            val bounds = Box(0, 0, 400, 800)
            val input = UiNode(ref = 1, className = "android.widget.EditText", text = value,
                desc = "Query", viewId = "x.y:id/q", bounds = Box(0, 0, 400, 80), editable = true, focused = true)
            val rest = listOf("Navigation", "Overview", "Options", "Help").mapIndexed { index, text ->
                UiNode(ref = index + 2, className = "android.widget.TextView", text = text,
                    bounds = Box(0, 100 + index * 60, 400, 145 + index * 60))
            }
            val windows = listOf(UiWindow(1, WindowKind.APP, "x.y", null, bounds,
                UiNode(bounds = bounds, children = listOf(input) + rest)))
            val formatted = ScreenFormat.format(ScreenInput(id, "Example", "x.y", 400, 800, false, windows))
            return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Example", "x.y", readPackages = setOf("x.y")),
                formatted, ScreenFormat.observationKeys(windows), complete = true)
        }
        private var current = capture("")
        override fun nowMs() = clock
        override fun check(): RuntimeStop? = null
        override fun observe() = RuntimeDispatch(frame = current)
        override fun reference(screenId: String) = current.takeIf { it.snapshot.id == screenId }
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            check(action is PlanAction.Type)
            val node = checkNotNull(target)
            val previous = current
            wait.onBeforeDispatch?.invoke(previous)
            wait.onExistingDispatchCapture?.invoke(previous)
            wait.onDispatchObservation?.invoke(previous)
            val ticket = checkNotNull(trace.beginAction(owner,
                PhoneAction.Type(previous.snapshot.id, node.id, action.text, action.submit),
                TargetInfo(previous.snapshot.id, node.id, "输入框", "Query", "x.y", "Example", false, false, true,
                    viewId = "x.y:id/q", inputLabel = "Query")))
            actions++
            clock++
            current = capture(action.text)
            trace.finish(ticket, ok = true, staleRejected = false, postObservationAvailable = true, screenChanged = true)
            return await(current, wait).copy(inputLabel = "Query")
        }
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
            check(wait.condition?.invoke(current)?.let { it == ConditionCheck.Met } != false)
            return RuntimeDispatch(frame = current,
                waitedFor = if (wait.condition == null) WaitedFor.STABLE else WaitedFor.EXPECT)
        }
    }

    private class Training(length: Int, split: Boolean = false, required: Boolean = false, conditionCopies: Int = 29) {
        private val tasks = PhoneTasks(clock = { 1_000L })
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
        private val trace = PhoneTaskTrace().also { it.start(owner) }
        val host = InputHost(owner, trace)
        val runs: List<PhoneSkillScriptCompiler.Run>
        val snapshot: PhoneTaskTrace.Snapshot
        init {
            val values = listOf("a".repeat(length), "b".repeat(length), "c".repeat(length))
            val locator = mapOf("view_id" to "x.y:id/q")
            val typed = values.map { value -> buildMap<String, Any?> {
                put("do", "type"); put("on", locator); put("text", value)
                if (required) put("expect", mapOf("app" to "x.y"))
            } }
            val read = mapOf("do" to "read", "expect" to mapOf("all" to List(conditionCopies) {
                mapOf("text_equals" to mapOf("on" to locator, "text" to values.last()))
            }))
            val calls = if (split) listOf(typed.take(2), typed.takeLast(1) + read) else listOf(typed + read)
            runs = calls.map { steps ->
                val plan = PhonePlanParser.parse(Json.write(mapOf("screen" to "main", "steps" to steps)))
                val result = PhoneInterpreter(host).run(plan, { 60_000L })
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertTrue(result.steps.all { it.completed })
                PhoneSkillScriptCompiler.Run(plan, result)
            }
            assertEquals(3, host.actions)
            assertEquals(3, runs.flatMap { it.result.steps }.count { it.observedPostconditions.firstOrNull() is PlanCondition.TextEquals })
            assertEquals(conditionCopies, (runs.last().result.steps.last().satisfiedExpect as PlanCondition.AllOf).conditions.size)
            trace.complete(owner, eligible = true)
            snapshot = checkNotNull(trace.snapshot(owner))
            assertTrue(snapshot.canLearn)
            assertTrue(snapshot.canDraft)
            assertNull(snapshot.gap)
        }
        fun prepared() = runs.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { prior, run ->
            PhoneSkillScriptCompiler.appendPrepared(prior, PhoneSkillScriptCompiler.prepareRun(run.plan, run.result))
        }
        fun compile(usePrepared: Boolean) = if (usePrepared)
            PhoneSkillScriptCompiler.compilePrepared(snapshot, prepared().map { it.record }, listOf(PhoneSkillScript.App("x.y")))
        else PhoneSkillScriptCompiler.compile(snapshot, runs, listOf(PhoneSkillScript.App("x.y")))
        fun arguments(script: PhoneSkillScript): Map<String, String> = arguments(script, runs.flatMap { it.plan.steps })
        companion object {
            fun arguments(script: PhoneSkillScript, original: List<PlanStep>): Map<String, String> {
                val values = original.mapNotNull { (it.action as? PlanAction.Type)?.text }
                return script.steps.filter { it["do"] == "type" }.mapIndexed { index, step ->
                    (step["text"] as Map<*, *>)["parameter"] as String to values[index]
                }.toMap()
            }
        }
    }

    private fun ready(result: PhoneSkillScriptCompiler.Result): PhoneSkillScript {
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    @Test fun directCompilationRejectsOriginalValuesExpandedPastThePlanLimit() {
        val training = Training(2_000)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), training.compile(false))
    }

    @Test fun preparedCompilationRejectsOriginalValuesExpandedPastThePlanLimit() {
        val training = Training(2_000)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), training.compile(true))
    }

    @Test fun separatelyValidCallsShareOneExpandedTextBudget() {
        val training = Training(2_000, split = true)
        for (run in training.runs) {
            val prepared = PhoneSkillScriptCompiler.prepareRun(run.plan, run.result)
            assertNull(prepared.record.rejection)
            val script = checkNotNull(prepared.record.script)
            assertEquals(run.plan.steps.size, script.bind(Training.arguments(script, run.plan.steps)).steps.size)
        }
        val appended = training.prepared()
        assertTrue(appended.all { it.record.script == null && it.record.rejection == PhoneSkillScriptCompiler.Reason.LIMIT })
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), training.compile(true))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), training.compile(false))
    }

    @Test fun shorterOriginalValuesRemainReplayableAfterStorageAndReopening() {
        val training = Training(1_000)
        for (prepared in listOf(false, true)) {
            val script = ready(training.compile(prepared))
            val values = training.arguments(script)
            val bound = script.bind(values)
            assertEquals(4, bound.steps.size)
            assertEquals(29, (bound.steps.last().expect as PlanCondition.AllOf).conditions.size)
            assertTrue(bound.steps.take(3).all { it.expect is PlanCondition.TextEquals })
            val root = temp.newFolder().also { File(it, "root/.dsh").mkdirs() }
            val native = temp.newFolder()
            fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy, { 1_000L })
            val document = PhoneSkillDocument("phone-budget-test", "Input procedure", "Enter and verify text", "When editing the field",
                listOf("x.y"), PhoneSkillDocument.englishHeadings.mapValues { "Enter the requested values and verify the field." }, true)
            val writer = store()
            val saved = writer.accept(writer.putDraft(document, PhoneSkillOrigin("budget-test", training.owner.taskId), script = script.toMap()).id)
            val reopened = store().get(saved.document.name)
            val loaded = PhoneSkillScript.parse(checkNotNull(reopened.script))
            assertEquals(Json.write(script.toMap()), Json.write(loaded.toMap()))
            assertEquals(bound, loaded.bind(values))
            val replay = PhoneSkillScriptReplay(store()).prepare(saved.document.name, values)
            assertTrue(replay is PhoneSkillScriptReplay.Preparation.Ready)
            assertEquals(bound, (replay as PhoneSkillScriptReplay.Preparation.Ready).plan)
            assertEquals(3, training.host.actions)
            println("expandedBudget prepared=$prepared shortBind=ready actions=${training.host.actions} templateBytes=${Json.write(script.toMap()).toByteArray(Charsets.UTF_8).size}")
        }
    }

    @Test fun optionalObservedAdditionsCannotDisplaceTheOriginalRequiredConditions() {
        for (split in listOf(false, true)) {
            val training = Training(2_000, split = split, required = true)
            for (prepared in listOf(false, true)) {
                val script = ready(training.compile(prepared))
                val bound = script.bind(training.arguments(script))
                assertEquals(4, bound.steps.size)
                assertTrue(bound.steps.take(3).all { it.expect == PlanCondition.App("x.y") })
                assertEquals(training.runs.last().plan.steps.last().expect, bound.steps.last().expect)
                assertEquals(3, training.host.actions)
                println("expandedBudget prepared=$prepared split=$split required=preserved actions=${training.host.actions}")
            }
        }
    }

    @Test fun crossCallRequiredConditionsCannotBeRemovedToFitTheTextLimit() {
        val training = Training(2_000, split = true, required = true, conditionCopies = 30)
        for (run in training.runs) {
            val prepared = PhoneSkillScriptCompiler.prepareRun(run.plan, run.result)
            assertNull(prepared.record.rejection)
            val script = checkNotNull(prepared.record.script)
            assertEquals(run.plan.steps.size, script.bind(Training.arguments(script, run.plan.steps)).steps.size)
        }
        for (prepared in listOf(false, true))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), training.compile(prepared))
    }
}
