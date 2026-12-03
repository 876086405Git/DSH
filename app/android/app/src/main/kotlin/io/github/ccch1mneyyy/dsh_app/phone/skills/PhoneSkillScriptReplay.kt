package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Either
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome

/** Prepare and settle on the existing skill-store worker; core executes the plan outside that worker. */
internal class PhoneSkillScriptReplay(private val store: PhoneSkillStore) {
    /** Core owns this owner's permissions and scheduling. Resolving alone never executes or scores. */
    @Suppress("UNUSED_PARAMETER")
    fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner): Either<String, PhonePlan> =
        when (val prepared = prepare(name, params)) {
            is Preparation.NotStarted -> Either.Left(prepared.message)
            is Preparation.Ready -> Either.Right(prepared.plan)
        }

    fun interface Runtime {
        fun run(plan: PhonePlan): PhonePlanResult
    }

    enum class NotStartedReason(val message: String) {
        NOT_FOUND("技能不存在，未开始回放。"), // l10n:keep 模型的未开始说明。
        SUSPENDED("技能已停用，未开始回放。"), // l10n:keep 模型的未开始说明。
        NO_SCRIPT("技能没有可回放脚本，未开始回放。"), // l10n:keep 模型的未开始说明。
        INVALID_SCRIPT("技能脚本格式不适用，未开始回放。"), // l10n:keep 模型的未开始说明。
        MISSING_PARAMETERS("技能参数不完整，未开始回放。"), // l10n:keep 模型的未开始说明。
        INVALID_PARAMETERS("技能参数不正确，未开始回放。"), // l10n:keep 模型的未开始说明。
    }

    sealed interface Preparation {
        data class NotStarted(val reason: NotStartedReason, val missing: List<String> = emptyList()) : Preparation, Reply {
            val message: String get() = reason.message
        }

        /** The same ready object must return to the skill-store worker after core completes execution. */
        class Ready internal constructor(
            val plan: PhonePlan,
            private val store: PhoneSkillStore,
            private val name: String,
            private val fingerprint: String,
            private val script: PhoneSkillScript,
            private val appsChanged: Boolean,
            private val documentApps: List<String>,
        ) : Preparation {
            val readStamp = PhoneSkillReadStamp(name, fingerprint)
            private var settled = false
            private var finished: Reply.Finished? = null
            private var terminalMiss = false

            fun prepareRepair(runs: PhoneSkillRuns, use: PhoneSkillRuns.ScriptUse?, result: PhonePlanResult) {
                terminalMiss = runs.prepareRepair(use, script, documentApps, plan, result)
            }

            fun settle(result: PhonePlanResult): Reply.Finished {
                finished?.let { return it }
                check(!settled) { "This skill execution has already failed." }
                val done = result.outcome == PlanOutcome.DONE
                val stopped = result.stoppedAt.takeUnless { done }
                val completed = if (done) script.steps.size else if (stopped != null) {
                    (stopped - 1).also { require(it in script.steps.indices) { "Invalid runtime stop position." } }
                } else {
                    // A final read-policy refusal is outside any failed plan step. Keep only
                    // the contiguous returned prefix; do not invent a failing instruction.
                    result.steps.take(script.steps.size).withIndex().takeWhile { (index, step) ->
                        step.step == index + 1 && step.completed
                    }.count()
                }
                val outcome = when (result.outcome) {
                    PlanOutcome.DONE -> "ok"
                    PlanOutcome.EXPECT_FAILED, PlanOutcome.NOT_FOUND, PlanOutcome.AMBIGUOUS -> "miss"
                    PlanOutcome.DENIED, PlanOutcome.SENSITIVE, PlanOutcome.STOPPED, PlanOutcome.TIMEOUT -> "void"
                }
                val needsRelearn = (appsChanged || terminalMiss) && outcome == "miss"
                val reply = Reply.Finished(result, script.steps.take(completed),
                    if (stopped == null) null else script.steps[completed],
                    if (done) emptyList() else script.steps.drop(completed + if (stopped == null) 0 else 1), needsRelearn)
                settled = true
                return try {
                    val recorded = record(outcome, needsRelearn)
                    reply.copy(stateChange = recorded.takeIf { it.change != null })
                } catch (_: Exception) {
                    // An IO failure may follow a committed count. Never repeat either actions or accounting.
                    reply.copy(accountingUncertain = true)
                }.also { finished = it }
            }

            /** Original runtime retired. Called on its worker; no old or replacement root is read. */
            fun closeWithoutAccounting() {
                settled = true
            }

            fun fail(failure: Exception): Nothing {
                if (!settled) {
                    settled = true
                    try { record("void", false) } catch (accounting: Exception) { failure.addSuppressed(accounting) }
                }
                throw failure
            }

            private fun record(outcome: String, needsRelearn: Boolean): PhoneSkillResult =
                store.record(name, outcome, expectedReadFingerprint = fingerprint, needsRelearn = needsRelearn)
        }
    }

    sealed interface Reply {
        /** Internal evidence only. Model rendering must not serialize these templates or per-step results. */
        data class Finished(val result: PhonePlanResult, val completed: List<Map<String, Any?>>,
            val failed: Map<String, Any?>?, val remaining: List<Map<String, Any?>>,
            val needsRelearn: Boolean, val accountingUncertain: Boolean = false,
            val stateChange: PhoneSkillResult? = null) : Reply
    }

    fun prepare(name: String, params: Map<*, *>, currentApps: List<PhoneSkillScript.App> = emptyList()): Preparation =
        prepare(name, params) { currentApps }

    /** Resolve metadata only for this already-parsed script, on the same store worker. */
    fun prepare(name: String, params: Map<*, *>, currentApps: (Set<String>) -> List<PhoneSkillScript.App>): Preparation {
        if (!PhoneSkillDocument.validName(name)) return Preparation.NotStarted(NotStartedReason.NOT_FOUND)
        val saved = try { store.get(name) } catch (problem: PhoneSkillProblem) {
            if (problem.code != "changed") throw problem
            return Preparation.NotStarted(NotStartedReason.NOT_FOUND)
        }
        if (saved.status.state == "suspended") return Preparation.NotStarted(NotStartedReason.SUSPENDED)
        val source = saved.script ?: return Preparation.NotStarted(NotStartedReason.NO_SCRIPT)
        val script = try { PhoneSkillScript.parse(source) } catch (_: IllegalArgumentException) {
            return Preparation.NotStarted(NotStartedReason.INVALID_SCRIPT)
        }
        val values = linkedMapOf<String, String>()
        for ((key, value) in params) {
            if (key !is String || value !is String) return Preparation.NotStarted(NotStartedReason.INVALID_PARAMETERS)
            values[key] = value
        }
        val missing = script.parameters.map { it.name }.filter { it !in values }
        if (missing.isNotEmpty()) return Preparation.NotStarted(NotStartedReason.MISSING_PARAMETERS, missing)
        val plan = try { script.bind(values) } catch (_: IllegalArgumentException) {
            return Preparation.NotStarted(NotStartedReason.INVALID_PARAMETERS)
        }
        val apps = currentApps(script.apps.map { it.packageName }.toSet())
        val changed = script.apps.any { compiled ->
            val current = apps.firstOrNull { it.packageName == compiled.packageName }
            current != null && (compiled.version != null && current.version != null && compiled.version != current.version ||
                compiled.signature != null && current.signature != null && compiled.signature != current.signature)
        }
        return Preparation.Ready(plan, store, name, saved.readFingerprint, script, changed, saved.document.apps)
    }

    /** Synchronous fixture adapter; the native resolvePlanSkill ABI leaves execution to core. */
    fun replay(name: String, params: Map<*, *>, runtime: Runtime,
        currentApps: List<PhoneSkillScript.App> = emptyList()): Reply = when (val prepared = prepare(name, params, currentApps)) {
        is Preparation.NotStarted -> prepared
        is Preparation.Ready -> {
            val result = try { runtime.run(prepared.plan) } catch (failure: Exception) { prepared.fail(failure) }
            prepared.settle(result)
        }
    }
}
