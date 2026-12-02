package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog

internal enum class BenchmarkPlanStrategy { ACTIONS_ONLY, READS_AND_ACTIONS }

/** A fake-model request retains the original steps whose response checks it must satisfy. */
internal sealed interface BenchmarkRequest {
    val steps: List<ModelStep>

    data class Single(val step: ModelStep) : BenchmarkRequest {
        override val steps = listOf(step)
    }

    data class Plan(
        override val steps: List<ModelStep>,
        val strategy: BenchmarkPlanStrategy = BenchmarkPlanStrategy.ACTIONS_ONLY,
    ) : BenchmarkRequest {
        init {
            require(steps.isNotEmpty())
            require(steps.all { PhonePlanRequests.supports(it, strategy) })
            require(steps.dropLast(1).none { it.checksResponse() }) {
                "A plan cannot hide an intermediate response assertion"
            }
            require(steps.all { it.thinkMs == steps.first().thinkMs })
        }
    }
}

private fun ModelStep.checksResponse() = expect != null || expectInOrder.isNotEmpty() || expectError

/** Script literals only: no access to DeviceFrame, future screens, or stale numbered targets. */
internal object PhonePlanRequests {
    fun single(steps: List<ModelStep>): List<BenchmarkRequest> = steps.map { BenchmarkRequest.Single(it) }

    fun batch(steps: List<ModelStep>, strategy: BenchmarkPlanStrategy = BenchmarkPlanStrategy.ACTIONS_ONLY): List<BenchmarkRequest> = buildList {
        var index = 0
        while (index < steps.size) {
            val group = mutableListOf(steps[index++])
            if (supports(group.first(), strategy) && !group.first().checksResponse()) {
                while (index < steps.size) {
                    val next = steps[index]
                    if (!supports(next, strategy) || next.expectError || next.thinkMs != group.first().thinkMs) break
                    group += next
                    index++
                    if (next.checksResponse()) break
                }
            }
            add(if (group.size > 1) BenchmarkRequest.Plan(group, strategy) else BenchmarkRequest.Single(group.single()))
        }
    }

    // The original strategy is retained as a separate, reproducible comparison.
    fun supports(step: ModelStep, strategy: BenchmarkPlanStrategy = BenchmarkPlanStrategy.ACTIONS_ONLY): Boolean {
        // A plan waits for its action's native completion. A script that must first
        // observe an intermediate response keeps that original single-tool boundary.
        if (step.intermediateResponse) return false
        if (strategy == BenchmarkPlanStrategy.READS_AND_ACTIONS) when (step.tool) {
            PhoneToolCatalog.SCREEN -> return step.label == null && step.occurrence == null && step.args.isEmpty()
            // This script label denotes ScreenFormat's list role, not a future page's contents.
            PhoneToolCatalog.SCROLL -> return step.label == "可下滑" && step.occurrence == null &&
                step.args.keys == setOf("direction") && step.args["direction"] in setOf("up", "down", "left", "right")
        }
        val occurrenceSupported = step.occurrence == null ||
            (strategy == BenchmarkPlanStrategy.READS_AND_ACTIONS && step.occurrence >= 0)
        return step.label != null && occurrenceSupported && when (step.tool) {
            PhoneToolCatalog.TAP -> step.args.keys.all { it == "long" }
            PhoneToolCatalog.TYPE -> step.args.keys.all { it in setOf("text", "submit") }
            else -> false
        }
    }

    fun action(step: ModelStep, strategy: BenchmarkPlanStrategy = BenchmarkPlanStrategy.ACTIONS_ONLY): Map<String, Any?> {
        require(supports(step, strategy))
        if (step.tool == PhoneToolCatalog.SCREEN) return mapOf("do" to "read")
        if (step.tool == PhoneToolCatalog.SCROLL) return mapOf(
            "do" to "scroll", "on" to mapOf("role" to "list"), "dir" to step.args["direction"],
        )
        val label = checkNotNull(step.label)
        // The original draft script includes ScreenFormat's input role in its visible text match.
        val selector = if (step.tool == PhoneToolCatalog.TYPE) {
            mutableMapOf<String, Any?>("text" to label.removePrefix("输入框 "), "role" to "input")
        } else mutableMapOf<String, Any?>("text" to label)
        step.occurrence?.let { selector["index"] = it }
        return linkedMapOf<String, Any?>("do" to step.tool, "on" to selector).apply { putAll(step.args) }
    }
}
