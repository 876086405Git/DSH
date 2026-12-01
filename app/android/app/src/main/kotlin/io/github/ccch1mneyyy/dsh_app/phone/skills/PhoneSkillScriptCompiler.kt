package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.OpenTarget
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStep
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStepResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.name
import java.net.URLEncoder
import java.text.Normalizer

/** The request plan is transient input context, never a source of observed postconditions. */
internal object PhoneSkillScriptCompiler {
    data class Run(val plan: PhonePlan, val result: PhonePlanResult,
        val observations: Map<Int, Observation> = emptyMap())
    /** Temporary native facts until core supplies its non-JSON post-observation fields. */
    data class Observation(val foregroundPackage: String? = null, val observedExpect: PlanCondition? = null,
        val selection: Selection? = null, val localPopup: Boolean = false)
    data class Selection(val field: Field, val label: String) {
        enum class Field { TEXT, DESC }
    }
    enum class Reason(val message: String) {
        INELIGIBLE_TRACE("这次任务的执行记录不满足编译条件。"), // l10n:keep agent compile result
        UNSUCCESSFUL_RUN("计划没有完整成功，未生成技能脚本。"), // l10n:keep agent compile result
        UNKNOWN_STEP("执行结果与原计划步骤不对应。"), // l10n:keep agent compile result
        SKIPPED_STEP("计划含未执行的可选步骤，不能从此次执行学习。"), // l10n:keep agent compile result
        INCOMPATIBLE_SCREEN("执行记录与计划的屏幕不一致，不能编为一个计划。"), // l10n:keep agent compile result
        MISSING_OBSERVATION("缺少实际成立的后置条件。"), // l10n:keep agent compile result
        MISSING_RESOLUTION("缺少执行时可复用的字面定位结果。"), // l10n:keep agent compile result
        EMPTY_SELECTOR("去除输入残留后，选择器没有可用的字面属性。"), // l10n:keep agent compile result
        AMBIGUOUS_PARAMETER("相同输入值对应多个参数，无法确定字面属性应引用哪一个。"), // l10n:keep agent compile result
        PRIVATE_LITERAL("后置条件包含无法参数化的输入片段。"), // l10n:keep agent compile result
        INVALID_INPUT("编译输入或生成的计划格式无效。"), // l10n:keep agent compile result
    }
    sealed interface Result {
        data class Ready(val script: PhoneSkillScript) : Result
        data class Rejected(val reason: Reason) : Result { val message get() = reason.message }
    }
    private class CannotCompile(val reason: Reason) : RuntimeException()
    private data class Entry(val run: Int, val step: PlanStep, val result: PlanStepResult, val observation: Observation)
    private data class Source(val index: Int, val value: String, val label: String, val field: String,
        val selector: Boolean = false, val name: Pair<Int, String>? = null)
    private data class Binding(val source: Source, val parameter: PhoneSkillScript.Parameter)

    fun compile(trace: PhoneTaskTrace.Snapshot, runs: List<Run>, apps: List<PhoneSkillScript.App> = emptyList()): Result {
        if (!trace.canDraft || trace.confirmationUnresolved) return Result.Rejected(Reason.INELIGIBLE_TRACE)
        val screens = (trace.steps.map { it.screen } + runs.map { it.plan.screen }).toSet()
        if (screens.size != 1) return Result.Rejected(Reason.INCOMPATIBLE_SCREEN)
        return try {
            Result.Ready(build(runs, apps, screens.single()))
        } catch (failure: CannotCompile) {
            Result.Rejected(failure.reason)
        } catch (_: IllegalArgumentException) {
            Result.Rejected(Reason.INVALID_INPUT)
        }
    }

    private fun build(runs: List<Run>, apps: List<PhoneSkillScript.App>, screen: PhoneScreen): PhoneSkillScript {
        require(runs.isNotEmpty())
        val rows = runs.flatMapIndexed { runIndex, run ->
            if (run.result.outcome != PlanOutcome.DONE) reject(Reason.UNSUCCESSFUL_RUN)
            val positions = (1..run.plan.steps.size).toSet()
            val results = run.result.steps.associateBy { it.step }
            if (run.result.steps.size != positions.size || results.keys != positions) reject(Reason.UNKNOWN_STEP)
            require(run.observations.keys.all { it in positions })
            run.plan.steps.mapIndexed { index, step ->
                val result = results.getValue(index + 1)
                if (result.action != step.action.name) reject(Reason.UNKNOWN_STEP)
                if (result.skipped) reject(Reason.SKIPPED_STEP)
                Entry(runIndex, step, result, run.observations[index + 1] ?: Observation())
            }
        }
        require(rows.isNotEmpty())
        val sources = buildList {
            for ((index, row) in rows.withIndex()) {
                when (val action = row.step.action) {
                    is PlanAction.Type -> add(Source(index, action.text, row.result.textParameter ?: "input_${index + 1}",
                        "text", name = row.result.textParameter?.let { row.run to it }))
                    is PlanAction.Open -> if (action.target is OpenTarget.Url) {
                        add(Source(index, action.target.url, "url", "url"))
                    }
                    else -> Unit
                }
                row.observation.selection?.let { selection ->
                    require(row.step.action is PlanAction.Tap)
                    val target = row.result.resolved ?: reject(Reason.MISSING_RESOLUTION)
                    val (field, value) = when (selection.field) {
                        Selection.Field.TEXT -> "text" to target.text
                        Selection.Field.DESC -> "desc" to target.desc
                    }
                    add(Source(index, value ?: throw IllegalArgumentException(), selection.label, field, selector = true))
                }
            }
        }
        val privateText = sources.flatMap { source ->
            val normalized = Normalizer.normalize(source.value, Normalizer.Form.NFKC)
            listOf(source.value, source.value.trim(), normalized, normalized.trim())
        }.filter(String::isNotEmpty).distinct()
        val encodedText = privateText.flatMap { value ->
            val encoded = URLEncoder.encode(value, Charsets.UTF_8.name())
            if (encoded == value) emptyList() else listOf(encoded, encoded.replace("+", "%20"))
        }.distinct()
        fun containsPrivate(value: String) = privateText.any { value.contains(it, ignoreCase = true) } ||
            encodedText.any { value.contains(it, ignoreCase = true) }
        val names = linkedSetOf<String>()
        val named = mutableMapOf<Pair<Int, String>, Binding>()
        val bindings = sources.map { source ->
            val previous = source.name?.let(named::get)
            if (previous != null) {
                require(previous.source.value == source.value)
                Binding(source, previous.parameter)
            } else {
                val label = source.label.takeUnless(::containsPrivate)
                    ?.takeIf(String::isNotBlank) ?: "input_${source.index + 1}"
                val base = label.filter { it.isLetterOrDigit() || it == '_' }.ifEmpty { "input_${source.index + 1}" }
                var name = base
                var suffix = 2
                while (!names.add(name)) name = "${base}_${suffix++}"
                Binding(source, PhoneSkillScript.Parameter(name, label)).also { binding ->
                    source.name?.let { named[it] = binding }
                }
            }
        }
        fun reference(binding: Binding) = mapOf("parameter" to binding.parameter.name)
        fun exact(value: String): Binding? {
            val matching = bindings.filter { it.source.value == value }.distinctBy { it.parameter.name }
            return when (matching.size) {
                0 -> null
                1 -> matching.single()
                // The current input slot does not establish the source of another literal.
                else -> reject(Reason.AMBIGUOUS_PARAMETER)
            }
        }
        fun selector(value: PlanSelector): Map<String, Any?> {
            fun project(value: PlanSelector): Pair<Map<String, Any?>, Boolean> {
                val literal = value as? PlanSelector.Literal ?: reject(Reason.MISSING_RESOLUTION)
                val fields = linkedMapOf<String, Any?>()
                var reduced = false
                for ((field, text) in listOf("text" to literal.text, "desc" to literal.desc, "view_id" to literal.viewId)) {
                    if (text == null) continue
                    val parameter = exact(text)
                    // Literal retention is a policy; equal text alone does not establish semantic provenance.
                    if (parameter != null) fields[field] = reference(parameter)
                    else if (!containsPrivate(text)) fields[field] = text
                    else reduced = true
                }
                literal.role?.let { fields["role"] = it }
                if (fields.isEmpty()) reject(Reason.EMPTY_SELECTOR)
                literal.within?.let {
                    val (parent, parentReduced) = project(it)
                    fields["in"] = parent
                    reduced = reduced || parentReduced
                }
                // An ordinal belongs to the full predicate and its enclosing scopes.
                if (!reduced) literal.index?.let { fields["index"] = it }
                return fields to reduced
            }
            return project(value).first
        }
        fun condition(value: PlanCondition): Map<String, Any?> = when (value) {
            is PlanCondition.Exists -> mapOf("exists" to selector(value.selector))
            is PlanCondition.Gone -> mapOf("gone" to selector(value.selector))
            is PlanCondition.App -> mapOf("app" to value.packageName)
            PlanCondition.Changed -> mapOf("changed" to true)
            is PlanCondition.TextEquals -> {
                val parameter = exact(value.text)
                if (parameter == null && containsPrivate(value.text)) reject(Reason.PRIVATE_LITERAL)
                mapOf("text_equals" to mapOf("on" to selector(value.selector),
                    "text" to (parameter?.let(::reference) ?: value.text)))
            }
            is PlanCondition.AnyOf -> mapOf("any" to value.conditions.map { condition(it) })
            is PlanCondition.AllOf -> mapOf("all" to value.conditions.map { condition(it) })
        }
        fun input(index: Int, field: String) = reference(bindings.single {
            it.source.index == index && !it.source.selector && it.source.field == field
        })
        fun on(row: Entry, requested: PlanSelector?): PlanSelector? = row.result.resolved
            ?: if (requested == null) null else reject(Reason.MISSING_RESOLUTION)
        val compiled = rows.mapIndexed { index, row ->
            val step = linkedMapOf<String, Any?>("do" to row.step.action.name)
            when (val action = row.step.action) {
                is PlanAction.Open -> when (val target = action.target) {
                    is OpenTarget.App -> step["app"] = target.app
                    is OpenTarget.Url -> step["url"] = input(index, "url")
                }
                is PlanAction.Tap -> {
                    step["on"] = selector(on(row, action.on)!!)
                    if (action.long) step["long"] = true
                }
                is PlanAction.Type -> {
                    step["text"] = input(index, "text")
                    on(row, action.on)?.let { step["on"] = selector(it) }
                    if (action.submit) step["submit"] = true
                }
                is PlanAction.Scroll -> {
                    step["dir"] = action.direction.name.lowercase()
                    on(row, action.on)?.let { step["on"] = selector(it) }
                }
                is PlanAction.Key -> step["key"] = action.key.name.lowercase()
                is PlanAction.Wait -> step["until"] = condition(action.until)
                is PlanAction.Collect -> {
                    step["on"] = selector(on(row, action.on)!!)
                    step["max_pages"] = action.maxPages
                }
                PlanAction.Read -> Unit
            }
            val observed = row.observation.observedExpect
                ?: rows.getOrNull(index + 1)?.result?.resolved?.let(PlanCondition::Exists)
                ?: row.observation.foregroundPackage?.let(PlanCondition::App)
                ?: reject(Reason.MISSING_OBSERVATION)
            step["expect"] = condition(observed)
            if (row.observation.localPopup) step["optional"] = true
            row.step.timeoutMs?.let { step["timeout_ms"] = it }
            step
        }
        return PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1, "screen" to screen.name.lowercase(),
            "steps" to compiled, "parameters" to bindings.map { it.parameter }.distinctBy { it.name }
                .map { mapOf("name" to it.name, "label" to it.label) }, "apps" to apps.map { it.toMap() }))
    }

    private fun reject(reason: Reason): Nothing = throw CannotCompile(reason)
}
