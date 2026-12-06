package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.Json

/**
 * Delay inputs change only model thinking. The original actions, observations,
 * gates, event schedule and response assertions remain in PhoneDeviceBenchmarks.
 */
object PhoneDelayBenchmark {
    @JvmStatic fun main(args: Array<String>) {
        require(args.size in 2..3) { "Expected single|run|read_plan, legacy|main-delay-ms, and optional --all" }
        val route = args[0]
        require(route in setOf("single", "run", "read_plan"))
        val delay = args[1].takeUnless { it == "legacy" }?.toLong()?.also { require(it >= 0) }
        val all = args.size == 3
        if (all) require(args[2] == "--all")
        val scenarios = PhoneDeviceBenchmarks.scenarios()
            .filter { all || it.id != "login-code-refused-handoff" }
        check(scenarios.size == if (all) 25 else 24)
        val rows = mutableListOf<BenchmarkRow>()
        val results = scenarios.map { original ->
            val scenario = if (delay == null) original else
                original.copy(model = original.model.map { it.copy(thinkMs = delay) })
            val requests = when (route) {
                "single" -> PhonePlanRequests.single(scenario.model)
                "read_plan" -> PhonePlanRequests.batch(scenario.model, BenchmarkPlanStrategy.READS_AND_ACTIONS)
                else -> PhonePlanRequests.batch(scenario.model)
            }
            try {
                val row = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests)
                rows += row
                mapOf(
                    "scenario" to scenario.id, "goal_verified" to true,
                    "main_model_calls" to row.modelCalls, "fast_model_calls" to 0,
                    "main_tool_output_chars" to row.outputChars, "fast_observation_chars" to 0,
                    "elapsed_ms" to row.elapsedMs, "time_accounting_ms" to row.timeAccountingMs,
                    "assertion_failures" to emptyList<String>(), "row_tsv" to row.tsv(),
                )
            } catch (failure: IllegalStateException) {
                // A failed original checkpoint is a measured non-completion.
                // No complete row was produced: do not invent partial totals.
                mapOf(
                    "scenario" to scenario.id, "goal_verified" to false,
                    "main_model_calls" to null, "fast_model_calls" to null,
                    "main_tool_output_chars" to null, "fast_observation_chars" to null,
                    "elapsed_ms" to null, "time_accounting_ms" to null,
                    "assertion_failures" to listOf(failure.message ?: failure.javaClass.simpleName),
                    "row_tsv" to null,
                )
            }
        }
        println(Json.write(mapOf(
            "schema_version" to 1, "route" to route,
            "delay_mode" to if (delay == null) "legacy" else "uniform",
            "main_delay_ms" to delay, "rows" to results,
            "tsv" to if (rows.size == scenarios.size) PhoneDeviceBenchmarks.report(rows) else null,
        )))
    }
}
