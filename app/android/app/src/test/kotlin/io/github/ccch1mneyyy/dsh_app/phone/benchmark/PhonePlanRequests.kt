package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog

/** A fake-model request retains the original steps whose response checks it must satisfy. */
internal sealed interface BenchmarkRequest {
    val steps: List<ModelStep>

    data class Single(val step: ModelStep) : BenchmarkRequest {
        override val steps = listOf(step)
    }

    data class Plan(override val steps: List<ModelStep>) : BenchmarkRequest {
        init {
            require(steps.isNotEmpty())
            require(steps.all(PhonePlanRequests::supports))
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

    fun batch(steps: List<ModelStep>): List<BenchmarkRequest> = buildList {
        var index = 0
        while (index < steps.size) {
            val group = mutableListOf(steps[index++])
            if (supports(group.first()) && !group.first().checksResponse()) {
                while (index < steps.size) {
                    val next = steps[index]
                    if (!supports(next) || next.expectError || next.thinkMs != group.first().thinkMs) break
                    group += next
                    index++
                    if (next.checksResponse()) break
                }
            }
            add(if (group.size > 1) BenchmarkRequest.Plan(group) else BenchmarkRequest.Single(group.single()))
        }
    }

    // Collection output, handoff and intermediate keyboard/loading checks remain separate requests.
    fun supports(step: ModelStep): Boolean = step.label != null && step.occurrence == null && when (step.tool) {
        PhoneToolCatalog.TAP -> step.args.keys.all { it == "long" }
        PhoneToolCatalog.TYPE -> step.args.keys.all { it in setOf("text", "submit") }
        else -> false
    }

    fun action(step: ModelStep): Map<String, Any?> {
        require(supports(step))
        val label = checkNotNull(step.label)
        // The original draft script includes ScreenFormat's input role in its visible text match.
        val selector = if (step.tool == PhoneToolCatalog.TYPE) {
            mapOf("text" to label.removePrefix("输入框 "), "role" to "input")
        } else mapOf("text" to label)
        return linkedMapOf<String, Any?>("do" to step.tool, "on" to selector).apply { putAll(step.args) }
    }
}
