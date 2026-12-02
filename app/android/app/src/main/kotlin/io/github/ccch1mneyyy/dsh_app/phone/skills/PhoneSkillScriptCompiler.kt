package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.runtime.OpenTarget
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanParser
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStep
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStepResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.name
import java.net.URLEncoder
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Collections
import java.util.Locale

/** The request plan is transient input context, never a source of observed postconditions. */
internal object PhoneSkillScriptCompiler {
    data class Run(val plan: PhonePlan, val result: PhonePlanResult,
        val observations: Map<Int, Observation> = emptyMap())
    /** Native facts consumed while the raw call is still transient. */
    data class Observation(val foregroundPackage: String? = null, val observedExpect: PlanCondition? = null,
        val selection: Selection? = null, val localPopup: Boolean = false, val inputLabel: String? = null)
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
        LIMIT("执行记录超过技能学习的保留上限。"), // l10n:keep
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

    /** A verified native close, sanitized against all task inputs before retention.
     * The global trace position is temporary evidence, not persisted application knowledge. */
    data class ClosedControl(val packageName: String, val label: String, val traceIndex: Int)

    /** Task-drain payload. The template contains the parameterized locators and observed conditions;
     * the result contains only receipts, counters and native package facts, never page/input text. */
    class RunRecord internal constructor(
        val screen: PhoneScreen,
        val result: PhonePlanResult,
        val script: PhoneSkillScript?,
        val rejection: Reason?,
        internal val admitted: Boolean = false,
        val closedControls: List<ClosedControl> = emptyList(),
        val knowledgeLimited: Boolean = false,
    )

    /** Call-local preparation. Retain only appendPrepared's return value in the existing run scope;
     * pass its records, without these temporary matching fingerprints, to the drained task. */
    class PreparedRun internal constructor(val record: RunRecord, inputs: List<InputFingerprint>) {
        internal val inputs = immutable(inputs.map { it.copy(
            steps = Collections.unmodifiableSet(LinkedHashSet(it.steps)), privateValues = immutable(it.privateValues)) })
    }
    internal data class ValueFingerprint(val length: Int, val digest: String, val folded: Boolean = false)
    internal data class InputFingerprint(val name: String, val call: Int, val steps: Set<Int>,
        val exact: ValueFingerprint, val privateValues: List<ValueFingerprint>)

    /** Does not grant learning eligibility. Raw plans/results never escape in the returned value. */
    fun prepareRun(plan: PhonePlan, result: PhonePlanResult, observations: Map<Int, Observation> =
        result.steps.associate { it.step to Observation(it.packageAfter, it.satisfiedExpect, inputLabel = it.inputLabel) }): PreparedRun {
        val safeResult = receiptOnly(plan, result)
        fun failed(reason: Reason) = PreparedRun(RunRecord(plan.screen, safeResult, null, reason), emptyList())
        return try {
            if (plan.steps.size !in 1..PhoneTaskTrace.MAX_STEPS || result.steps.size > PhoneTaskTrace.MAX_STEPS)
                reject(Reason.LIMIT)
            if (result.outcome != PlanOutcome.DONE || result.steps.any { !it.completed }) reject(Reason.UNSUCCESSFUL_RUN)
            val positions = (1..plan.steps.size).toSet()
            val results = result.steps.associateBy { it.step }
            if (result.steps.size != positions.size || results.keys != positions) reject(Reason.UNKNOWN_STEP)
            require(observations.keys.all { it in positions })
            val inputs = mutableListOf<InputFingerprint>()
            val named = mutableMapOf<String, Int>()
            val references = mutableMapOf<Pair<Int, String>, String>()
            val labels = mutableMapOf<String, MutableSet<String>>()
            fun source(value: String, number: Int, field: String, name: String? = null, label: String? = null) {
                if (value.length > PhoneTaskTrace.MAX_BYTES) reject(Reason.LIMIT)
                val exact = fingerprint(value)
                val previous = name?.let(named::get)
                val index = previous ?: inputs.size
                if (previous != null) {
                    require(inputs[index].exact == exact)
                    inputs[index] = inputs[index].copy(steps = inputs[index].steps + number)
                } else {
                    val parameter = "input_${index + 1}"
                    inputs += InputFingerprint(parameter, 0, setOf(number), exact, privateFingerprints(value))
                    name?.let { named[it] = index }
                }
                references[number to field] = inputs[index].name
                label?.let { labels.getOrPut(inputs[index].name) { linkedSetOf() } += it }
            }
            for ((index, step) in plan.steps.withIndex()) {
                val number = index + 1
                val actual = results.getValue(number)
                if (actual.action != step.action.name) reject(Reason.UNKNOWN_STEP)
                if (actual.skipped) reject(Reason.SKIPPED_STEP)
                when (val action = step.action) {
                    is PlanAction.Type -> source(action.text, number, "text", actual.textParameter, observations[number]?.inputLabel)
                    is PlanAction.Open -> if (action.target is OpenTarget.Url) source(action.target.url, number, "url")
                    else -> Unit
                }
                observations[number]?.selection?.let { selection ->
                    require(step.action is PlanAction.Tap)
                    val target = actual.resolved ?: reject(Reason.MISSING_RESOLUTION)
                    source(when (selection.field) {
                        Selection.Field.TEXT -> target.text
                        Selection.Field.DESC -> target.desc
                    } ?: reject(Reason.MISSING_RESOLUTION), number, "selection")
                }
            }
            fun input(number: Int, field: String) = parameter(references.getValue(number to field))
            val steps = plan.steps.mapIndexed { index, step ->
                val number = index + 1
                val actual = results.getValue(number)
                val facts = observations[number] ?: Observation()
                if (step.expect != null && facts.observedExpect == null) reject(Reason.MISSING_OBSERVATION)
                fun on(requested: PlanSelector?): Map<String, Any?>? = actual.resolved?.let(::literal)
                    ?: if (requested == null) null else reject(Reason.MISSING_RESOLUTION)
                linkedMapOf<String, Any?>("do" to step.action.name).apply {
                    when (val action = step.action) {
                        is PlanAction.Open -> when (val target = action.target) {
                            is OpenTarget.App -> put("app", target.app)
                            is OpenTarget.Url -> put("url", input(number, "url"))
                        }
                        is PlanAction.Tap -> { put("on", on(action.on)!!); if (action.long) put("long", true) }
                        is PlanAction.Type -> {
                            put("text", input(number, "text")); on(action.on)?.let { put("on", it) }
                            if (action.submit) put("submit", true)
                        }
                        is PlanAction.Scroll -> {
                            put("dir", action.direction.name.lowercase()); on(action.on)?.let { put("on", it) }
                        }
                        is PlanAction.Key -> put("key", action.key.name.lowercase())
                        is PlanAction.Wait -> put("until", conditionMap(actual.satisfiedUntil ?: action.until))
                        is PlanAction.Collect -> {
                            put("on", on(action.on)!!); put("max_pages", action.maxPages)
                            action.until?.let { put("until", it) }
                        }
                        PlanAction.Read -> Unit
                    }
                    val observed = facts.observedExpect ?: facts.foregroundPackage?.let(PlanCondition::App)
                        ?: reject(Reason.MISSING_OBSERVATION)
                    put("expect", conditionMap(observed))
                    if (facts.localPopup) put("optional", true)
                    step.timeoutMs?.let { put("timeout_ms", it) }
                }
            }
            val document = scriptDocument(plan.screen, steps, inputs.map { it.name },
                labels.mapNotNull { (name, values) -> values.singleOrNull()?.let { name to it } }.toMap())
            val scan = PrivacyScan(inputs)
            val script = sanitize(document, inputs, scan)
            val receipts = safeResult.copy(steps = immutable(safeResult.steps.map { step ->
                step.copy(textParameter = references[step.step to "text"])
            }))
            val prepared = PreparedRun(RunRecord(plan.screen, receipts, script, null), immutable(inputs))
            if (retainedBytes(listOf(prepared)) > PhoneTaskTrace.MAX_BYTES) reject(Reason.LIMIT)
            withKnowledge(listOf(prepared), scan, false) {
                result.steps.asSequence().flatMap { it.localActions.asSequence() }.mapNotNull { local ->
                    if (local.outcome != PlanOutcome.DONE || local.closed != true || local.resolved == null || local.label.isBlank())
                        return@mapNotNull null
                    val pkg = PhoneTaskTrace.safePackage(local.packageName) ?: return@mapNotNull null
                    val index = local.traceIndex?.takeIf { it in 0 until PhoneTaskTrace.MAX_STEPS } ?: return@mapNotNull null
                    ClosedControl(pkg, local.label, index)
                }
            }.single()
        } catch (failure: CannotCompile) { failed(failure.reason)
        } catch (_: IllegalArgumentException) { failed(Reason.INVALID_INPUT) }
    }

    /** Rechecks both old and new literals against all inputs before any candidate is retained.
     * Input fingerprints are bounded task memory, not a persisted dictionary or a privacy classifier. */
    fun appendPrepared(previous: List<PreparedRun>, next: PreparedRun): List<PreparedRun> {
        val combined = previous + next
        fun failed(reason: Reason): List<PreparedRun> {
            var remainingSteps = PhoneTaskTrace.MAX_STEPS
            var remainingBytes = PhoneTaskTrace.MAX_BYTES.toLong()
            var limited = combined.size > PhoneTaskTrace.MAX_STEPS
            val records = mutableListOf<PreparedRun>()
            for (value in combined.take(PhoneTaskTrace.MAX_STEPS)) {
                val old = value.record
                var result = old.result.copy(steps = immutable(old.result.steps.take(remainingSteps)))
                if (result.steps.size != old.result.steps.size) limited = true
                fun cleared() = PreparedRun(RunRecord(old.screen, result, null, reason, true), emptyList())
                var record = cleared()
                if (retainedBytes(listOf(record)) > remainingBytes) {
                    limited = true
                    result = result.copy(steps = emptyList())
                    record = cleared()
                }
                val bytes = retainedBytes(listOf(record))
                if (bytes > remainingBytes) break
                records += record
                remainingBytes -= bytes
                remainingSteps -= result.steps.size
            }
            return immutable(if (!limited) records else records.map {
                PreparedRun(RunRecord(it.record.screen, it.record.result, null, Reason.LIMIT, true), emptyList())
            })
        }
        if (combined.size > PhoneTaskTrace.MAX_STEPS || combined.sumOf { it.record.result.steps.size } > PhoneTaskTrace.MAX_STEPS)
            return failed(Reason.LIMIT)
        if (previous.any { !it.record.admitted }) return failed(Reason.INVALID_INPUT)
        combined.firstNotNullOfOrNull { it.record.rejection }?.let { return failed(it) }
        return try {
            val call = previous.size + 1
            val names = next.inputs.associate { it.name to "run_${call}_${it.name}" }
            val nextInputs = next.inputs.map { it.copy(name = names.getValue(it.name), call = call) }
            val renamed = rename(checkNotNull(next.record.script).toMap(), names)
            val receipts = next.record.result.copy(steps = immutable(next.record.result.steps.map { step ->
                step.copy(textParameter = step.textParameter?.let(names::getValue))
            }))
            val prepared = previous + PreparedRun(RunRecord(next.record.screen, receipts,
                PhoneSkillScript.parse(renamed), null, true), immutable(nextInputs))
            val inputs = prepared.flatMap { it.inputs }
            val scan = PrivacyScan(inputs)
            val labels = prepared.flatMap { checkNotNull(it.record.script).parameters }.groupBy { it.name }
                .mapValues { (name, values) -> values.firstOrNull { it.label != name }?.label ?: name }
            val cleaned = prepared.map { value ->
                val script = sanitize(checkNotNull(value.record.script).toMap(), inputs, scan, labels)
                PreparedRun(RunRecord(value.record.screen, value.record.result, script, null, true), value.inputs)
            }
            if (retainedBytes(cleaned) > PhoneTaskTrace.MAX_BYTES) reject(Reason.LIMIT)
            withKnowledge(cleaned, scan, combined.any { it.record.knowledgeLimited }) { index ->
                combined[index].record.closedControls.asSequence()
            }
        } catch (failure: CannotCompile) { failed(failure.reason)
        } catch (_: IllegalArgumentException) { failed(Reason.INVALID_INPUT) }
    }

    /** Scripts consume their original budget first. A derived fact failure clears only this table,
     * remains sticky across appends, and cannot revoke the original script or page knowledge. */
    private fun withKnowledge(base: List<PreparedRun>, scan: PrivacyScan, limited: Boolean,
        candidates: (Int) -> Sequence<ClosedControl>): List<PreparedRun> {
        fun retain(value: PreparedRun, facts: List<ClosedControl>, failed: Boolean): PreparedRun = value.record.let { old ->
            PreparedRun(RunRecord(old.screen, old.result, old.script, old.rejection, old.admitted,
                immutable(facts), failed), value.inputs)
        }
        fun cleared() = immutable(base.map { retain(it, emptyList(), true) })
        if (limited) return cleared()
        var bytes = retainedBytes(base)
        return try {
            immutable(base.mapIndexed { index, value ->
                val facts = linkedSetOf<ClosedControl>()
                for (fact in candidates(index)) {
                    if (fact in facts || scan.containsPrivate(fact.label)) continue
                    bytes += closedControlBytes(fact)
                    if (bytes > PhoneTaskTrace.MAX_BYTES) reject(Reason.LIMIT)
                    facts += fact
                }
                retain(value, facts.toList(), false)
            })
        } catch (failure: CannotCompile) {
            if (failure.reason != Reason.LIMIT) throw failure
            cleared()
        }
    }

    /** Final task eligibility is checked here, using only admitted records with no input fingerprints. */
    fun compilePrepared(trace: PhoneTaskTrace.Snapshot, runs: List<RunRecord>,
                        apps: List<PhoneSkillScript.App> = emptyList()): Result {
        if (!trace.canDraft || trace.confirmationUnresolved) return Result.Rejected(Reason.INELIGIBLE_TRACE)
        return try {
            require(runs.isNotEmpty() && runs.all { it.admitted })
            runs.firstNotNullOfOrNull { it.rejection }?.let(::reject)
            val screens = (trace.steps.map { it.screen } + runs.map { it.screen }).toSet()
            if (screens.size != 1) reject(Reason.INCOMPATIBLE_SCREEN)
            val scripts = runs.map { checkNotNull(it.script) }
            if (scripts.sumOf { it.steps.size } > PhonePlanParser.MAX_STEPS) reject(Reason.LIMIT)
            val parameters = scripts.flatMap { it.parameters }.distinctBy { it.name }
            val document = scriptDocument(screens.single(), scripts.flatMap { it.steps }, parameters.map { it.name },
                parameters.associate { it.name to it.label }) +
                ("apps" to apps.map { it.toMap() })
            Result.Ready(PhoneSkillScript.parse(document))
        } catch (failure: CannotCompile) { Result.Rejected(failure.reason)
        } catch (_: IllegalArgumentException) { Result.Rejected(Reason.INVALID_INPUT) }
    }

    /** A compilation-only view of an actually completed prefix. The original miss is never changed.
     * For a literal tap, a dispatched NOT_FOUND (for example a stale driver target) has resolved set. */
    fun prepareRepairPrefix(original: PhoneSkillScript, plan: PhonePlan, result: PhonePlanResult): List<PreparedRun>? {
        if (original.parameters.isNotEmpty() || original.revision == Int.MAX_VALUE ||
            plan != original.bind(emptyMap()) || plan.steps.any { hasInput(it.action) } ||
            result.sourceReadDenied || result.outcome != PlanOutcome.NOT_FOUND || result.stoppedAt != plan.steps.size ||
            result.steps.size != plan.steps.size) return null
        val last = plan.steps.last()
        if (last.optional || (last.action as? PlanAction.Tap)?.on !is PlanSelector.Literal) return null
        if (result.steps.withIndex().any { (index, step) -> step.step != index + 1 ||
                step.action != plan.steps[index].action.name || !step.completed || step.skipped } ||
            result.steps.last().resolved != null || result.steps.last().localActions.isNotEmpty()) return null
        if (plan.steps.size == 1) return emptyList()
        val prefix = plan.copy(steps = plan.steps.dropLast(1))
        val prepared = prepareRun(prefix, result.copy(outcome = PlanOutcome.DONE, stoppedAt = null,
            steps = result.steps.dropLast(1)))
        if (prepared.record.rejection != null || prepared.inputs.isNotEmpty() ||
            prepared.record.script?.bind(emptyMap()) != prefix) return null
        return appendPrepared(emptyList(), prepared).takeIf { it.all { row -> row.record.rejection == null } }
    }

    fun hasInput(action: PlanAction): Boolean = action is PlanAction.Type ||
        action is PlanAction.Open && action.target is OpenTarget.Url

    /** The ordinary receipts, retained template and repair prefix/recovery share one task allowance. */
    fun repairFits(original: PhoneSkillScript, metadata: List<String>, ordinary: List<PreparedRun>,
                   repair: List<PreparedRun>): Boolean =
        original.steps.size + (ordinary + repair).sumOf { it.record.result.steps.size } <= PhoneTaskTrace.MAX_STEPS &&
            256L + metadata.sumOf { it.toByteArray(Charsets.UTF_8).size.toLong() } +
            Json.write(original.toMap()).toByteArray(Charsets.UTF_8).size + retainedBytes(ordinary + repair) <= PhoneTaskTrace.MAX_BYTES

    /** Uses the same privacy/eligibility compiler, then keeps the original equivalent prefix maps. */
    fun compileRepair(trace: PhoneTaskTrace.Snapshot, original: PhoneSkillScript, records: List<RunRecord>,
                      apps: List<PhoneSkillScript.App>): PhoneSkillScript? {
        if (!trace.canLearn || original.parameters.isNotEmpty() || original.revision == Int.MAX_VALUE) return null
        val compiled = (compilePrepared(trace, records, apps) as? Result.Ready)?.script ?: return null
        if (compiled.parameters.isNotEmpty()) return null
        val prefix = original.steps.size - 1
        val before = original.bind(emptyMap())
        val after = compiled.bind(emptyMap())
        if (before.screen != after.screen || after.steps.size <= prefix ||
            before.steps.take(prefix) != after.steps.take(prefix)) return null
        return try {
            PhoneSkillScript.parse(compiled.toMap() + mapOf("revision" to original.revision + 1,
                "steps" to original.steps.take(prefix) + compiled.steps.drop(prefix)))
        } catch (_: IllegalArgumentException) { null }
    }

    private fun receiptOnly(plan: PhonePlan, result: PhonePlanResult) = result.copy(
        candidates = emptyList(), screen = null, message = null,
        steps = immutable(result.steps.take(PhoneTaskTrace.MAX_STEPS).map { step -> step.copy(
            action = step.action.takeIf { it in ACTIONS } ?: "unknown", resolved = null,
            textParameter = if (plan.steps.getOrNull(step.step - 1)?.action is PlanAction.Type) "input_${step.step}" else null,
            output = null, packageAfter = PhoneTaskTrace.safePackage(step.packageAfter), satisfiedExpect = null, inputLabel = null,
            satisfiedUntil = null, localActions = emptyList(),
        ) }))

    private fun literal(selector: PlanSelector): Map<String, Any?> {
        val value = selector as? PlanSelector.Literal ?: reject(Reason.MISSING_RESOLUTION)
        return buildMap {
            value.text?.let { put("text", it) }; value.desc?.let { put("desc", it) }
            value.viewId?.let { put("view_id", it) }; value.role?.let { put("role", it) }
            value.within?.let { put("in", literal(it)) }; value.index?.let { put("index", it) }
        }
    }

    private fun conditionMap(value: PlanCondition): Map<String, Any?> = when (value) {
        is PlanCondition.Exists -> mapOf("exists" to literal(value.selector))
        is PlanCondition.Gone -> mapOf("gone" to literal(value.selector))
        is PlanCondition.App -> mapOf("app" to (PhoneTaskTrace.safePackage(value.packageName) ?: reject(Reason.INVALID_INPUT)))
        PlanCondition.Changed -> mapOf("changed" to true)
        is PlanCondition.TextEquals -> mapOf("text_equals" to mapOf("on" to literal(value.selector), "text" to value.text))
        is PlanCondition.AnyOf -> mapOf("any" to value.conditions.map(::conditionMap))
        is PlanCondition.AllOf -> mapOf("all" to value.conditions.map(::conditionMap))
    }

    private fun parameter(name: String): Map<String, Any?> = mapOf("parameter" to name)
    private fun scriptDocument(screen: PhoneScreen, steps: List<Map<String, Any?>>, names: List<String>,
                               labels: Map<String, String> = emptyMap()): Map<String, Any?> =
        mapOf("version" to 1, "revision" to 1, "screen" to screen.name.lowercase(), "steps" to steps,
            "parameters" to names.distinct().map { mapOf("name" to it, "label" to (labels[it] ?: it)) }, "apps" to emptyList<Any>())

    private fun sanitize(document: Map<String, Any?>, inputs: List<InputFingerprint>, scan: PrivacyScan,
                         labels: Map<String, String> = (document["parameters"] as List<*>).associate {
                             objectMap(it).let { parameter -> parameter["name"] as String to parameter["label"] as String }
                         }): PhoneSkillScript {
        val byName = inputs.associateBy { it.name }
        fun select(matches: List<InputFingerprint>): String {
            // The current input slot does not establish the source of another literal.
            return (matches.distinctBy { it.name }.singleOrNull()
                ?: reject(Reason.AMBIGUOUS_PARAMETER)).name
        }
        fun text(value: Any?, dropPrivate: Boolean = false): Any? {
            if (value is Map<*, *>) {
                val old = byName[value["parameter"]] ?: reject(Reason.INVALID_INPUT)
                return parameter(select(inputs.filter { it.exact == old.exact }))
            }
            val literal = value as? String ?: reject(Reason.INVALID_INPUT)
            val exact = scan.exact(literal)
            val matches = inputs.filter { it.exact == exact }
            if (matches.isNotEmpty()) return parameter(select(matches))
            if (scan.containsPrivate(literal)) {
                if (dropPrivate) return null
                reject(Reason.PRIVATE_LITERAL)
            }
            return literal
        }
        fun selector(raw: Any?, allowReduction: Boolean = true, allowScopeReduction: Boolean = true,
            actionTarget: Boolean = false): Map<String, Any?> {
            fun project(raw: Any?): Pair<Map<String, Any?>, Boolean> {
                val fields = linkedMapOf<String, Any?>()
                var reduced = false
                for ((key, value) in objectMap(raw)) when (key) {
                    "text", "desc", "view_id" -> {
                        val cleaned = text(value, dropPrivate = true)
                        if (cleaned == null) reduced = true else fields[key] = cleaned
                    }
                    "role" -> fields[key] = value
                    "in" -> {
                        val (parent, parentReduced) = project(value)
                        if (parentReduced && !allowScopeReduction) reject(Reason.PRIVATE_LITERAL)
                        fields[key] = parent
                        reduced = reduced || parentReduced
                    }
                    "index" -> fields[key] = value
                    else -> reject(Reason.INVALID_INPUT)
                }
                if (listOf("text", "desc", "view_id", "role").none(fields::containsKey)) reject(Reason.EMPTY_SELECTOR)
                // An ordinal belongs to the full predicate and its enclosing scopes.
                if (reduced) fields.remove("index")
                return fields to reduced
            }
            val (fields, reduced) = project(raw)
            if (reduced && !allowReduction) reject(Reason.PRIVATE_LITERAL)
            if (actionTarget && reduced && !hasLocatorAttribute(fields)) reject(Reason.EMPTY_SELECTOR)
            return fields
        }
        // Replay conditions must retain their full observed predicate.
        fun condition(raw: Any?): Map<String, Any?> = objectMap(raw).mapValues { (key, value) -> when (key) {
            "exists" -> selector(value, allowReduction = false, allowScopeReduction = false)
            "gone" -> selector(value, allowReduction = false)
            "text_equals" -> objectMap(value).let {
                mapOf("on" to selector(it["on"], allowReduction = false), "text" to text(it["text"]))
            }
            "any", "all" -> (value as? List<*> ?: reject(Reason.INVALID_INPUT)).map(::condition)
            "app", "changed" -> value
            else -> reject(Reason.INVALID_INPUT)
        } }
        val steps = (document["steps"] as List<*>).map { raw ->
            val step = objectMap(raw)
            step.mapValues { (key, value) -> when (key) {
                "on" -> selector(value, actionTarget = step["do"] == "tap" || step["do"] == "type")
                "until" -> if (step["do"] == "collect") text(value) else condition(value)
                "expect" -> condition(value)
                else -> value
            } }
        }
        val used = linkedSetOf<String>()
        fun references(value: Any?) {
            when (value) {
                is Map<*, *> -> if (value.keys == setOf("parameter")) used += value["parameter"] as String
                    else value.values.forEach(::references)
                is List<*> -> value.forEach(::references)
            }
        }
        references(steps)
        require(used.all { it in byName })
        return PhoneSkillScript.parse(document + mapOf("steps" to steps,
            "parameters" to inputs.map { it.name }.distinct().filter { it in used }.map { name ->
                val label = labels[name]?.takeIf { it.length <= 300 && it.isNotBlank() && it.none(Char::isISOControl) }
                    ?.takeUnless { it != name && scan.containsPrivate(it) } ?: name
                mapOf("name" to name, "label" to label)
            }))
    }

    @Suppress("UNCHECKED_CAST")
    private fun objectMap(value: Any?) = value as? Map<String, Any?> ?: reject(Reason.INVALID_INPUT)
    private fun hasLocatorAttribute(fields: Map<String, Any?>): Boolean =
        listOf("text", "desc", "view_id").any(fields::containsKey) ||
            fields["in"]?.let { hasLocatorAttribute(objectMap(it)) } == true

    private fun rename(value: Map<String, Any?>, names: Map<String, String>): Map<String, Any?> {
        fun visit(item: Any?): Any? = when (item) {
            is Map<*, *> -> if (item.keys == setOf("parameter")) parameter(names.getValue(item["parameter"] as String))
                else item.entries.associate { it.key as String to visit(it.value) }
            is List<*> -> item.map(::visit)
            else -> item
        }
        val parameters = (value["parameters"] as List<*>).map { raw ->
            val parameter = objectMap(raw)
            val old = parameter["name"] as String
            val name = names.getValue(old)
            mapOf("name" to name, "label" to parameter["label"].let { if (it == old) name else it })
        }
        return objectMap(visit(value)) + ("parameters" to parameters)
    }

    private fun privateFingerprints(value: String): List<ValueFingerprint> {
        val normalized = Normalizer.normalize(value, Normalizer.Form.NFKC)
        val plain = listOfNotNull(value, value.trim(), normalized, normalized.trim(),
            ScreenFormat.normalizeText(value), ScreenFormat.clean(value))
            .filter(String::isNotEmpty).distinct()
        return (plain.map { fingerprint(fold(it)).copy(folded = true) } + plain.flatMap { input ->
            val encoded = URLEncoder.encode(input, Charsets.UTF_8.name())
            if (encoded == input) emptyList() else listOf(encoded, encoded.replace("+", "%20"))
                .map { fingerprint(fold(it)).copy(folded = true) }
        }).distinct()
    }
    private fun fingerprint(value: String) = ValueFingerprint(value.length, hash(MessageDigest.getInstance("SHA-256"), value, 0, value.length))
    // Keep simple-case pairs together before full string casing expands characters.
    private fun fold(value: String) = buildString(value.length) {
        var index = 0
        while (index < value.length) {
            val point = value.codePointAt(index)
            appendCodePoint(Character.toLowerCase(Character.toUpperCase(point)))
            index += Character.charCount(point)
        }
    }.uppercase(Locale.ROOT)
    // Comparison only: exact input identities and retained literals keep their original strings.
    private fun comparisonForms(value: String) = listOf(value, Normalizer.normalize(value, Normalizer.Form.NFKC)).distinct()
    private fun hash(digest: MessageDigest, value: String, start: Int, length: Int): String {
        digest.reset()
        for (index in start until start + length) {
            digest.update((value[index].code ushr 8).toByte()); digest.update(value[index].code.toByte())
        }
        val bytes = digest.digest()
        val hex = "0123456789abcdef"
        return buildString(bytes.size * 2) { for (byte in bytes) {
            val value = byte.toInt() and 255
            append(hex[value ushr 4]); append(hex[value and 15])
        } }
    }
    private class PrivacyScan(inputs: List<InputFingerprint>) {
        private val values = inputs.flatMap { it.privateValues }.groupBy { it.length to it.folded }
            .mapValues { it.value.map { value -> value.digest }.toSet() }
        private val digest = MessageDigest.getInstance("SHA-256")
        private var remaining = 2_000_000
        private fun digest(value: String, start: Int, length: Int): String {
            remaining -= maxOf(1, length)
            if (remaining < 0) reject(Reason.LIMIT)
            return hash(digest, value, start, length)
        }
        fun exact(value: String) = ValueFingerprint(value.length, digest(value, 0, value.length))
        fun containsPrivate(value: String): Boolean {
            for (candidate in comparisonForms(value)) {
                var folded: String? = null
                for ((shape, hashes) in values) {
                    val (length, ignoreCase) = shape
                    val source = if (!ignoreCase) candidate else folded ?: fold(candidate).also { folded = it }
                    if (length > source.length) continue
                    for (start in 0..source.length - length) if (digest(source, start, length) in hashes) return true
                }
            }
            return false
        }
    }
    private fun retainedBytes(runs: List<PreparedRun>): Long = runs.sumOf { run ->
        256L + Json.write(run.record.result.toJson()).toByteArray(Charsets.UTF_8).size +
            run.record.result.steps.sumOf { 128L + (it.packageAfter?.length ?: 0) } +
            (run.record.script?.let { Json.write(it.toMap()).toByteArray(Charsets.UTF_8).size } ?: 0) +
            run.inputs.sumOf { 256L + it.privateValues.size * 160L } +
            run.record.closedControls.sumOf(::closedControlBytes)
    }
    private fun closedControlBytes(value: ClosedControl): Long = 128L + Json.write(mapOf(
        "package" to value.packageName, "label" to value.label, "traceIndex" to value.traceIndex)).toByteArray(Charsets.UTF_8).size
    private fun <T> immutable(values: List<T>): List<T> = Collections.unmodifiableList(ArrayList(values))
    private val ACTIONS = setOf("open", "tap", "type", "scroll", "key", "wait", "collect", "read")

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
                    is PlanAction.Type -> add(Source(index, action.text, row.observation.inputLabel ?: row.result.inputLabel
                        ?: row.result.textParameter ?: "input_${index + 1}",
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
            listOfNotNull(source.value, source.value.trim(), normalized, normalized.trim(),
                ScreenFormat.normalizeText(source.value), ScreenFormat.clean(source.value))
        }.filter(String::isNotEmpty).distinct()
        val encodedText = privateText.flatMap { value ->
            val encoded = URLEncoder.encode(value, Charsets.UTF_8.name())
            if (encoded == value) emptyList() else listOf(encoded, encoded.replace("+", "%20"))
        }.distinct()
        val privateMatches = (privateText + encodedText).map(::fold).distinct()
        fun containsPrivate(value: String) = comparisonForms(value).any { candidate ->
            val folded = fold(candidate)
            privateMatches.any(folded::contains)
        }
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
        fun selector(value: PlanSelector, allowReduction: Boolean = true, allowScopeReduction: Boolean = true,
            actionTarget: Boolean = false): Map<String, Any?> {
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
                    if (parentReduced && !allowScopeReduction) reject(Reason.PRIVATE_LITERAL)
                    fields["in"] = parent
                    reduced = reduced || parentReduced
                }
                // An ordinal belongs to the full predicate and its enclosing scopes.
                if (!reduced) literal.index?.let { fields["index"] = it }
                return fields to reduced
            }
            val (fields, reduced) = project(value)
            if (reduced && !allowReduction) reject(Reason.PRIVATE_LITERAL)
            if (actionTarget && reduced && !hasLocatorAttribute(fields)) reject(Reason.EMPTY_SELECTOR)
            return fields
        }
        fun condition(value: PlanCondition): Map<String, Any?> = when (value) {
            is PlanCondition.Exists -> mapOf("exists" to selector(value.selector, allowReduction = false, allowScopeReduction = false))
            is PlanCondition.Gone -> mapOf("gone" to selector(value.selector, allowReduction = false))
            is PlanCondition.App -> mapOf("app" to value.packageName)
            PlanCondition.Changed -> mapOf("changed" to true)
            is PlanCondition.TextEquals -> {
                val parameter = exact(value.text)
                if (parameter == null && containsPrivate(value.text)) reject(Reason.PRIVATE_LITERAL)
                mapOf("text_equals" to mapOf("on" to selector(value.selector, allowReduction = false),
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
                    step["on"] = selector(on(row, action.on)!!, actionTarget = true)
                    if (action.long) step["long"] = true
                }
                is PlanAction.Type -> {
                    step["text"] = input(index, "text")
                    on(row, action.on)?.let { step["on"] = selector(it, actionTarget = true) }
                    if (action.submit) step["submit"] = true
                }
                is PlanAction.Scroll -> {
                    step["dir"] = action.direction.name.lowercase()
                    on(row, action.on)?.let { step["on"] = selector(it) }
                }
                is PlanAction.Key -> step["key"] = action.key.name.lowercase()
                is PlanAction.Wait -> step["until"] = condition(row.result.satisfiedUntil ?: action.until)
                is PlanAction.Collect -> {
                    step["on"] = selector(on(row, action.on)!!)
                    step["max_pages"] = action.maxPages
                    action.until?.let { value ->
                        val parameter = exact(value)
                        if (parameter == null && containsPrivate(value)) reject(Reason.PRIVATE_LITERAL)
                        step["until"] = parameter?.let(::reference) ?: value
                    }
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
