package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.io.File
import java.nio.file.Files

/**
 * An explicitly invoked B-profile experiment, never an automatically run JUnit test.
 * Training uses the unchanged read-plan requests and public-response assertions. The
 * second device receives only the real compiler's script and bound synthetic inputs.
 */
object PhoneReplayBenchmark {
    private const val MAIN_DELAY_MS = 2_000L
    private const val FAST_DELAY_MS = 500L
    private const val EXCLUDED_SCENARIO = "login-code-refused-handoff"

    @JvmStatic fun main(args: Array<String>) {
        require(args.isEmpty()) { "Replay measures the fixed B profile and all 24 scenarios" }
        val directory = Files.createTempDirectory("phone-replay-benchmark-").toFile()
        try {
            val scenarios = PhoneDeviceBenchmarks.scenarios()
                .filter { it.id != EXCLUDED_SCENARIO }.sortedBy { it.id }
            check(scenarios.size == 24)
            val rows = scenarios.map { original ->
                val scenario = original.copy(model = original.model.map { it.copy(thinkMs = MAIN_DELAY_MS) })
                measure(scenario, File(directory, scenario.id))
            }
            val report = Json.write(linkedMapOf(
                "schema_version" to 1, "route" to "replay",
                "main_delay_ms" to MAIN_DELAY_MS, "fast_delay_ms" to FAST_DELAY_MS,
                "compilation_elapsed_ms" to null,
                "compilation_time_scope" to "not_measured_outside_logical_clock",
                "replay_setup_scope" to "fresh_device_task_clock; accepted_compiler_output_installed_before_model_request",
                "stopped_at_indexing" to "native_one_based_plan_step",
                "rows" to rows,
            ))
            System.out.write((report + "\n").toByteArray(Charsets.UTF_8))
            System.out.flush()
        } finally { directory.deleteRecursively() }
    }

    private data class Training(
        val metrics: Map<String, Any?>,
        val compilation: PhoneReplaySkills.Compilation,
        val requests: List<BenchmarkRequest>,
    )

    private fun measure(scenario: BenchmarkScenario, directory: File): Map<String, Any?> {
        val training = train(scenario, File(directory, "training"))
        val compilation = when (val result = training.compilation) {
            is PhoneReplaySkills.Compilation.Ready -> linkedMapOf(
                "status" to "compiled", "reason" to null, "details" to null,
                "script_steps" to result.compiled.script.steps.size,
                "parameter_names" to result.compiled.script.parameters.map { it.name },
                "recorded_plan_step_counts" to result.compiled.planStepCounts,
                "script" to result.compiled.script.toMap(),
            )
            is PhoneReplaySkills.Compilation.Rejected -> linkedMapOf(
                "status" to if (training.metrics["goal_verified"] == true) "not_compiled" else "training_failed",
                "reason" to result.reason, "details" to result.detail,
                "script_steps" to null, "parameter_names" to emptyList<String>(),
            )
        }
        val replay = (training.compilation as? PhoneReplaySkills.Compilation.Ready)?.let {
            replay(scenario, File(directory, "replay"), it.compiled, training.requests)
        }
        return linkedMapOf("scenario" to scenario.id, "read_plan" to training.metrics,
            "compilation" to compilation, "replay" to replay)
    }

    private fun train(scenario: BenchmarkScenario, directory: File): Training {
        val requests = PhonePlanRequests.batch(scenario.model, BenchmarkPlanStrategy.READS_AND_ACTIONS)
        check(requests.flatMap { it.steps } == scenario.model) { "Training must retain every original script step" }
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            PhoneReplaySkills(fixture, directory, "${scenario.id}-training").use { skills ->
                val model = ScriptedPhoneModel()
                val measured = Calls(fixture, skills)
                val failures = mutableListOf<String>()
                for (request in requests) {
                    // Model inputs contain only literals and already returned public observations.
                    val constructed = try {
                        when (request) {
                            is BenchmarkRequest.Single -> request.step.tool to model.request(request.step)
                            is BenchmarkRequest.Plan -> PhoneToolCatalog.RUN to model.requestPlan(request.steps, request.strategy)
                        }
                    } catch (failure: IllegalStateException) {
                        // A missing/ambiguous public target is this task's original model
                        // assertion, not a compiler or infrastructure failure. No tool was sent.
                        failures += "training request: ${failure.message ?: failure.javaClass.simpleName}"
                        break
                    }
                    val (tool, arguments) = constructed
                    val output = measured.call("training", tool, arguments)
                    if (request is BenchmarkRequest.Plan) checked(failures, "training native result") {
                        val result = checkNotNull(output.nativePlanResult) { "The real interpreter must produce a result" }
                        if (!output.isError) check(result.outcome == PlanOutcome.DONE &&
                            result.steps.size == request.steps.size && result.steps.all { it.completed })
                    }
                    checked(failures, "training response") { model.receive(output, request.steps.last()) }
                    if (failures.isNotEmpty()) break // The original runner stops at its first failed checkpoint.
                }
                checked(failures, "training device and gate completion") {
                    fixture.finish(measured.count, measured.outputChars)
                }
                val metrics = measured.metrics(failures, complete = measured.count == requests.size)
                // This drains the genuine task recorder exactly once. Compiler/store CPU time
                // is not represented by the synthetic device clock or reported as zero cost.
                val compilation = skills.compileTraining(failures.isEmpty())
                return Training(metrics, compilation, requests)
            }
        }
    }

    private fun replay(scenario: BenchmarkScenario, directory: File, compiled: PhoneReplaySkills.Compiled,
        trainingRequests: List<BenchmarkRequest>): Map<String, Any?> {
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            PhoneReplaySkills(fixture, directory, "${scenario.id}-replay").use { skills ->
                val arguments = skills.install(compiled)
                val measured = Calls(fixture, skills)
                val output = measured.call("replay", PhoneToolCatalog.RUN, arguments)
                val native = output.nativePlanResult
                val initialFailures = mutableListOf<String>()
                checked(initialFailures, "initial native replay") {
                    check(!output.isError && native != null && native.outcome == PlanOutcome.DONE) {
                        "Replay did not return DONE: ${output.text}"
                    }
                    check(native.steps.size == compiled.script.steps.size && native.steps.all { it.completed }) {
                        "Replay did not acknowledge every compiled step"
                    }
                }
                checkOriginalGoal(initialFailures, output, trainingRequests)
                checked(initialFailures, "initial device and gate completion") {
                    fixture.finish(measured.count, measured.outputChars)
                }
                val uninterrupted = initialFailures.isEmpty()
                var failures: List<String> = initialFailures.toList()
                var recoveryCalls = 0
                if (!uninterrupted) {
                    // A public handback has no verified action prefix. Observe once, never
                    // replay a tap/type or use private settled-step data to pick a new action.
                    val screenArguments = scenario.model.firstOrNull { it.tool == PhoneToolCatalog.SCREEN }
                        ?.args ?: emptyMap()
                    val observed = measured.call("recovery", PhoneToolCatalog.SCREEN, screenArguments)
                    recoveryCalls++
                    val recoveryFailures = mutableListOf<String>()
                    checked(recoveryFailures, "recovery observation") {
                        check(!observed.isError) { "Recovery read failed: ${observed.text}" }
                    }
                    checkOriginalGoal(recoveryFailures, observed, trainingRequests)
                    checked(recoveryFailures, "recovery device and gate completion") {
                        fixture.finish(measured.count, measured.outputChars)
                    }
                    failures = recoveryFailures.toList()
                }
                val metrics = measured.metrics(failures)
                skills.finish(failures.isEmpty())
                return metrics + linkedMapOf(
                    "replay_succeeded" to uninterrupted,
                    "initial_replay_outcome" to native?.outcome?.wire,
                    "stopped_at" to native?.stoppedAt,
                    "initial_assertion_failures" to initialFailures.toList(),
                    "recovery_attempted" to (recoveryCalls != 0),
                    "recovery_main_model_calls" to recoveryCalls,
                    "recovery_policy" to "one_public_screen_no_write_retry",
                )
            }
        }
    }

    /**
     * A single public replay result cannot establish a vanished intermediate screen.
     * Keep such checkpoints explicitly unverified; collection-only step.output and the
     * driver's private future frames are not substitutes for original public responses.
     */
    private fun checkOriginalGoal(failures: MutableList<String>, output: ToolOutput,
        requests: List<BenchmarkRequest>) {
        for ((index, request) in requests.dropLast(1).withIndex()) {
            val checkpoint = request.steps.last()
            if (checkpoint.expect != null || checkpoint.expectInOrder.isNotEmpty() ||
                checkpoint.expectError || checkpoint.intermediateResponse) {
                failures += "Original response checkpoint ${index + 1} is not exposed by this single replay response"
            }
        }
        checked(failures, "original final response") {
            ScriptedPhoneModel().receive(output, requests.last().steps.last())
        }
    }

    /** Only benchmark assertions are caught. Build, store, compiler and execution exceptions escape. */
    private inline fun checked(failures: MutableList<String>, context: String, assertion: () -> Unit) {
        try { assertion() }
        catch (failure: IllegalStateException) { failures += "$context: ${failure.message ?: failure.javaClass.simpleName}" }
    }

    private class Calls(private val fixture: PhoneBenchmarkFixture, private val skills: PhoneReplaySkills) {
        var count = 0
            private set
        var outputChars = 0L
            private set
        private val calls = mutableListOf<Map<String, Any?>>()

        fun call(phase: String, tool: String, arguments: Map<String, Any?>): ToolOutput {
            val start = fixture.clock.now - 1
            fixture.clock.advance(MAIN_DELAY_MS, "main_model")
            count++
            val dispatched = fixture.clock.now - 1
            val output = skills.core.call(tool, arguments)
            outputChars += output.text.length
            calls += linkedMapOf(
                "call" to count, "phase" to phase, "tool" to tool, "arguments" to arguments.toMap(),
                "request_started_ms" to start, "dispatched_at_ms" to dispatched,
                "returned_at_ms" to fixture.clock.now - 1,
                "text" to output.text, "is_error" to output.isError,
                "native_result" to output.nativePlanResult?.toJson(),
            )
            return output
        }

        fun metrics(failures: List<String>, complete: Boolean = true): Map<String, Any?> {
            val observed = linkedMapOf<String, Any?>(
                "main_model_calls" to count, "fast_model_calls" to 0,
                "main_tool_output_chars" to outputChars, "fast_observation_chars" to 0,
                "elapsed_ms" to fixture.clock.now - 1, "time_accounting_ms" to fixture.clock.timeTotals(),
            )
            // If an original request was never reached, these are observed prefix costs,
            // not the cost of the full read-plan sequence. Keep the missing totals unknown.
            return linkedMapOf<String, Any?>(
                "goal_verified" to failures.isEmpty(), "assertion_failures" to failures.toList(),
                "timing_complete" to complete,
            ).apply {
                putAll(if (complete) observed else observed.mapValues { null })
                put("observed_prefix", if (complete) null else observed)
                put("calls", calls.toList())
            }
        }
    }
}
