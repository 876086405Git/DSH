package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import io.github.ccch1mneyyy.dsh_app.phone.skills.*
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Test-only wiring of the production run recorder, compiler, store and skill resolver.
 * The caller supplies a fresh device fixture for each pass and verifies its original goals.
 * Synthetic input values stay in this training fixture; no script or observation is invented.
 */
internal class PhoneReplaySkills(
    private val fixture: PhoneBenchmarkFixture,
    directory: File,
    runId: String,
) : AutoCloseable {
    data class Compiled(
        val script: PhoneSkillScript,
        val params: Map<String, String>,
        val origin: PhoneSkillOrigin,
        val planStepCounts: List<Int>,
    )

    sealed interface Compilation {
        data class Ready(val compiled: Compiled) : Compilation
        data class Rejected(val reason: String, val detail: String) : Compilation
    }

    private data class Input(val field: String, val value: String)
    private data class RecordedInputs(val actions: List<String>, val inputs: Map<Int, Input>)

    val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)
    private val key = PhoneSkillRuns.Key("benchmark", runId)
    private var owner: PhoneTasks.Owner? = null
    private var epoch: Long? = null
    private val recordedInputs = mutableListOf<RecordedInputs>()
    private var finished = false
    private val rootfs = File(directory, "rootfs").also {
        check(File(it, "root/.dsh").mkdirs() || File(it, "root/.dsh").isDirectory)
    }
    private val store = PhoneSkillStore(rootfs, File(directory, "native"),
        PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy, { fixture.clock.now })
    private val skillWorker = StoreWorker(store)

    private val environment = object : PhoneEnv by fixture.env {
        override fun onTaskStarted(owner: PhoneTasks.Owner) {
            check(this@PhoneReplaySkills.owner == null) { "A replay fixture must contain one native task" }
            this@PhoneReplaySkills.owner = owner
            epoch = checkNotNull(runs.start(owner, key.session, key.run))
            fixture.env.onTaskStarted(owner)
        }

        override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
            traceStart: Int?, traceEnd: Int?) {
            // Keep only the synthetic input slots needed to bind the compiler's eventual names.
            // The production recorder performs its own receipt-only projection and sanitization.
            recordedInputs += RecordedInputs(plan.steps.map { it.action.name },
                plan.steps.mapIndexedNotNull { index, step ->
                    val input = when (val action = step.action) {
                        is PlanAction.Type -> Input("text", action.text)
                        is PlanAction.Open -> (action.target as? OpenTarget.Url)?.let { Input("url", it.url) }
                        else -> null
                    }
                    input?.let { index to it }
                }.toMap())
            runs.recordPlan(owner, plan, result, traceStart, traceEnd)
        }

        override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
            onPrepared: (PhonePlan) -> Unit): Either<String, PhonePlan> =
            PhoneSkillPlanResolver.resolve(name, params, owner, runs, skillWorker,
                currentApps = { packages -> packages.map { PhoneSkillScript.App(it) } },
                onPrepared = onPrepared)
    }

    val core = PhoneCore(environment, fixture.tasks, ActionLog(clock = { fixture.clock.now }),
        fixture.worker, trace)

    /** Only the caller's unchanged response and device assertions can grant goalVerified. */
    fun compileTraining(goalVerified: Boolean): Compilation {
        val completed = finish(goalVerified)
        if (!goalVerified) return Compilation.Rejected("TRAINING_NOT_VERIFIED", "The original task checks did not pass.")
        if (completed == null) return Compilation.Rejected("NO_TASK_RECORD", "No native task record was produced.")
        // compilePrepared checks individual records. Production Service additionally requires
        // this whole-task action coverage before it offers a compiled script.
        if (!completed.planCoverageComplete) return Compilation.Rejected("PLAN_COVERAGE_INCOMPLETE",
            "Recorded run plans do not cover the complete task action range: runs=" + completed.plans.size +
                "; actions=" + completed.trace.steps.size + "; gap=" + completed.trace.gap +
                "; tap_xy=" + completed.trace.steps.any { it.action == PhoneTaskTrace.Action.TAP_XY } +
                "; userIntervened=" + completed.trace.userIntervened +
                "; confirmationUnresolved=" + completed.trace.confirmationUnresolved)
        val packages = (completed.trace.steps.mapNotNull { it.packageName } +
            completed.plans.flatMap { it.result.steps.mapNotNull { step -> step.packageAfter } }).toSet()
        return when (val compiled = PhoneSkillScriptCompiler.compilePrepared(completed.trace,
            completed.plans, packages.map { PhoneSkillScript.App(it) })) {
            is PhoneSkillScriptCompiler.Result.Rejected -> Compilation.Rejected(compiled.reason.name,
                compiled.message + " gap=" + completed.trace.gap +
                    "; userIntervened=" + completed.trace.userIntervened +
                    "; confirmationUnresolved=" + completed.trace.confirmationUnresolved)
            is PhoneSkillScriptCompiler.Result.Ready -> Compilation.Ready(Compiled(compiled.script,
                parameters(compiled.script), completed.from, recordedInputs.map { it.actions.size }))
        }
    }

    private fun parameters(script: PhoneSkillScript): Map<String, String> {
        check(script.steps.size == recordedInputs.sumOf { it.actions.size })
        val values = linkedMapOf<String, String>()
        var offset = 0
        for (record in recordedInputs) {
            for ((index, action) in record.actions.withIndex()) {
                val compiled = script.steps[offset + index]
                check(compiled["do"] == action)
                val input = record.inputs[index] ?: continue
                val reference = compiled[input.field] as? Map<*, *>
                    ?: error("The compiled input must declare a parameter")
                check(reference.keys == setOf("parameter"))
                val name = reference["parameter"] as String
                val old = values.putIfAbsent(name, input.value)
                check(old == null || old == input.value) { "One compiled parameter has conflicting training inputs" }
            }
            offset += record.actions.size
        }
        check(values.keys == script.parameters.map { it.name }.toSet())
        script.bind(values) // Validate through the real parameter and plan parser.
        return values.toMap()
    }

    /**
     * An accepted synthetic skill is the explicit second-pass benchmark precondition.
     * Only metadata is fixture-authored: script bytes come unchanged from the real compiler.
     * This setup is outside the second pass's model/device clock, not an automatic-learning claim.
     */
    fun install(compiled: Compiled): Map<String, Any?> {
        val document = PhoneSkillDocument("phone-benchmark-replay", "Benchmark replay",
            "Replay the previously verified synthetic task.", "When repeating the same benchmark task.",
            compiled.script.apps.map { it.packageName },
            PhoneSkillDocument.englishHeadings.mapValues { "Follow the compiled procedure and check the original task goal." }, true)
        val accepted = skillWorker.submit {
            store.accept(store.putDraft(document, compiled.origin, script = compiled.script.toMap()).id)
        }.get()
        check(Json.write(accepted.script) == Json.write(compiled.script.toMap())) { "The accepted script changed during storage" }
        return linkedMapOf("skill" to accepted.document.name, "params" to compiled.params)
    }

    fun finish(goalVerified: Boolean): PhoneSkillRuns.Drained? {
        check(!finished) { "A benchmark task is completed once" }
        finished = true
        skillWorker.drain()
        val original = owner ?: return null
        val generation = checkNotNull(epoch)
        check(runs.complete(original, generation, if (goalVerified) "completed" else "error"))
        val completed = runs.awaitFinish(key, generation)
        fixture.tasks.finish(original.taskId)
        return completed
    }

    override fun close() {
        try { skillWorker.close() } finally { runs.retire() }
    }

    /** A captured, serialized store origin, just as required by the production resolver. */
    private class StoreWorker(private val store: PhoneSkillStore) : PhoneSkillPlanResolver.Worker, AutoCloseable {
        private val executor = Executors.newSingleThreadExecutor { Thread(it, "phone-benchmark-skills") }
        private val failure = AtomicReference<Throwable?>()

        fun <T> submit(work: () -> T): CompletableFuture<T> = CompletableFuture<T>().also { result ->
            executor.execute {
                try { result.complete(work()) }
                catch (problem: Throwable) { result.completeExceptionally(problem) }
            }
        }

        override fun prepare(work: (PhoneSkillStore) -> Either<String, PhonePlan>) = submit { work(store) }

        override fun complete(work: (Boolean) -> Unit) {
            executor.execute {
                // This isolated fixture never replaces its store origin during a run.
                try { work(true) }
                catch (problem: Throwable) { failure.compareAndSet(null, problem) }
            }
        }

        fun drain() {
            // A wall-clock guard prevents a broken test worker from hanging the harness.
            // It is not part of the benchmark's elapsed-time measurement.
            submit {}.get(5, TimeUnit.SECONDS)
            failure.get()?.let { throw it }
        }

        override fun close() {
            try { drain() } finally { executor.shutdownNow() }
        }
    }
}
