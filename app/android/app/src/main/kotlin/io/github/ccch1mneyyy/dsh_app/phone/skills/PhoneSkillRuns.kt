package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneTaskSessions
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import java.util.UUID
import java.util.concurrent.CompletableFuture

internal data class PhoneSkillReadStamp(val name: String, val fingerprint: String)

/** Run-bound memory only. Registry callbacks never perform file IO or wait for the host. */
internal class PhoneSkillRuns(private val trace: PhoneTaskTrace) {
    data class Key(val session: String, val run: String)
    private class Read(val document: PhoneSkillDocument, val cursor: Int, val fingerprint: String, val suspended: Boolean,
        var end: Int? = null)
    data class Drained(val from: PhoneSkillOrigin, val trace: PhoneTaskTrace.Snapshot,
        val followed: PhoneSkillDocument?, val ambiguous: Boolean, val outcome: String, val hasNaturalUse: Boolean,
        val followedFingerprint: String? = null, val replayOnly: Boolean = false,
        val plans: List<PhoneSkillScriptCompiler.RunRecord> = emptyList(),
        val planCoverageComplete: Boolean = false,
        val repair: Repair? = null, val incompleteRead: Boolean = false)
    class ScriptUse internal constructor(internal val key: Key, internal val epoch: Long,
        internal val owner: PhoneTaskTrace.OwnerKey, internal val start: Int, internal val read: PhoneSkillReadStamp) {
        internal var end: Int? = null
        @Volatile internal var accountingConfirmed = false
    }
    class Repair internal constructor(val use: ScriptUse, val original: PhoneSkillScript,
        val apps: List<String>, val plans: List<PhoneSkillScriptCompiler.RunRecord>)
    private class RepairCandidate(val use: ScriptUse, val original: PhoneSkillScript, val apps: List<String>,
        var plans: List<PhoneSkillScriptCompiler.PreparedRun>) {
        var hasReplacementTap = false
    }
    private data class Covered(val use: ScriptUse, val end: Int)
    private class Run {
        var owner: PhoneTasks.Owner? = null
        val reads = mutableListOf<Read>()
        val covered = mutableListOf<Covered>()
        var plans = emptyList<PhoneSkillScriptCompiler.PreparedRun>()
        var planEnd = 0
        var planCalls = 0
        var pendingPlans = 0
        var planCoverage = true
        var scriptStarts = 0
        var lastScript: ScriptUse? = null
        var repair: RepairCandidate? = null
        val drained = CompletableFuture<Drained?>()
        var claimed = false
    }
    data class Offer(val from: PhoneSkillOrigin, val request: PhoneSkillDrafter.Request,
        val script: Map<String, Any?>? = null)
    private val runs = mutableMapOf<Key, Run>()
    private val offers = mutableMapOf<String, Offer>()
    private var generation = 0L

    @Synchronized fun epoch() = generation

    @Synchronized fun start(owner: PhoneTasks.Owner, session: String?, runId: String?): Long? {
        if (session == null || runId == null) return null
        val key = Key(session, runId)
        if (key !in runs && runs.size >= PhoneTaskSessions.MAX_RUNS_PER_LAUNCH) return null
        val run = reserve(key)
        if (run.owner != null) return null
        trace.start(owner)
        run.owner = owner
        return generation
    }

    private fun reserve(key: Key): Run = runs[key] ?: run {
        if (runs.size >= PhoneTaskSessions.MAX_RUNS_PER_LAUNCH) invalidSkill("Too many unresolved skill runs.")
        Run().also { runs[key] = it }
    }

    @Synchronized fun readSaved(key: Key, skills: List<PhoneSkillSaved>, expectedEpoch: Long) {
        if (generation != expectedEpoch) changedSkill()
        if (skills.isEmpty()) return
        val run = reserve(key)
        if (run.claimed || run.drained.isDone) return
        val cursor = run.owner?.let { trace.snapshot(it)?.steps?.size } ?: 0
        for (skill in skills) {
            val fingerprint = skill.readFingerprint
            val suspended = skill.status.state == "suspended"
            val previous = run.reads.lastOrNull { it.fingerprint == fingerprint }
            if (previous?.suspended != suspended) {
                previous?.end = cursor
                run.reads += Read(skill.document, cursor, fingerprint, suspended)
            }
        }
    }

    @Synchronized fun beginScript(owner: PhoneTasks.Owner, read: PhoneSkillReadStamp): ScriptUse? {
        val identity = PhoneTaskTrace.key(owner)
        val (key, run) = runs.entries.firstOrNull { it.value.owner?.let(PhoneTaskTrace::key) == identity } ?: return null
        if (run.drained.isDone) return null
        val cursor = trace.snapshot(owner)?.steps?.size ?: return null
        if (run.scriptStarts < 2) run.scriptStarts++
        if (run.scriptStarts != 1) run.repair = null
        return ScriptUse(key, generation, identity, cursor, read).also { run.lastScript = it }
    }

    /** Claim before accounting IO: a failed mirror write may already have committed the use. */
    @Synchronized fun finishScript(use: ScriptUse?) {
        if (use == null || use.epoch != generation) return
        val run = runs[use.key] ?: return
        val owner = run.owner ?: return
        if (PhoneTaskTrace.key(owner) != use.owner || run.drained.isDone || run.covered.any { it.use === use }) return
        val end = trace.snapshot(owner)?.steps?.size ?: return
        use.end = end
        if (end > use.start) run.covered += Covered(use, end)
    }

    /** Called by this invocation before its raw plan is recorded. Nothing is persisted here. */
    @Synchronized fun prepareRepair(use: ScriptUse?, original: PhoneSkillScript, apps: List<String>,
                                   plan: PhonePlan, result: PhonePlanResult): Boolean {
        if (use == null || use.epoch != generation || use.start != 0) return false
        val run = runs[use.key] ?: return false
        if (run.drained.isDone || run.lastScript !== use || run.scriptStarts != 1 ||
            run.planCalls != 0 || run.pendingPlans != 0 || run.owner?.let(PhoneTaskTrace::key) != use.owner) return false
        val prefix = PhoneSkillScriptCompiler.prepareRepairPrefix(original, plan, result) ?: return false
        if (!PhoneSkillScriptCompiler.repairFits(original, apps + use.read.name + use.read.fingerprint, run.plans, prefix)) return false
        run.repair = RepairCandidate(use, original, apps.toList(), prefix)
        return true
    }

    /** Only the live owner's pending repair supplies a bounded selector to dispatch observation. */
    @Synchronized fun repairTarget(owner: PhoneTasks.Owner): PlanAction.Tap? {
        val identity = PhoneTaskTrace.key(owner)
        val run = runs.values.firstOrNull { it.owner?.let(PhoneTaskTrace::key) == identity } ?: return null
        if (run.drained.isDone || run.scriptStarts != 1 || run.planCalls < 1) return null
        return run.repair?.original?.bind(emptyMap())?.steps?.last()?.action as? PlanAction.Tap
    }

    /** May run after drain: the same bounded use is shared with Service on the original worker. */
    @Synchronized fun confirmScriptAccounting(use: ScriptUse?, confirmed: Boolean) {
        if (use != null) use.accountingConfirmed = confirmed && use.epoch == generation
    }

    /** A call's raw inputs are transient. Only the compiler's bounded, jointly sanitized
     * records live in the existing run; the task drain never receives input fingerprints. */
    fun recordPlan(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult, start: Int?, end: Int?) {
        val identity = PhoneTaskTrace.key(owner)
        val captured = synchronized(this) {
            val entry = runs.entries.firstOrNull { it.value.owner?.let(PhoneTaskTrace::key) == identity }
                ?: return
            if (entry.value.drained.isDone) return
            entry.value.pendingPlans++
            Triple(entry.key, entry.value, generation)
        }
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        synchronized(this) {
            val (key, run, epoch) = captured
            if (generation != epoch || runs[key] !== run || run.drained.isDone ||
                run.owner?.let(PhoneTaskTrace::key) != identity) return
            run.plans = PhoneSkillScriptCompiler.appendPrepared(run.plans, prepared)
            if (run.planCalls <= PhoneTaskTrace.MAX_STEPS) run.planCalls++
            if (start == null || end == null || start != run.planEnd || end < start ||
                end > PhoneTaskTrace.MAX_STEPS || run.planCalls > PhoneTaskTrace.MAX_STEPS) {
                run.planCoverage = false
            }
            if (end != null) run.planEnd = end
            run.pendingPlans--
            run.repair?.let { candidate ->
                val first = run.planCalls == 1
                if (!run.planCoverage || run.scriptStarts != 1 || result.sourceReadDenied ||
                    plan.screen != candidate.original.bind(emptyMap()).screen ||
                    first && (start != 0 || end != candidate.use.end || plan != candidate.original.bind(emptyMap())) ||
                    !first && (plan.invocation != null || plan.steps.any { PhoneSkillScriptCompiler.hasInput(it.action) } ||
                        prepared.inputs.isNotEmpty() || prepared.record.script?.parameters?.isNotEmpty() != false ||
                        prepared.record.rejection != null)) {
                    run.repair = null
                } else {
                    if (!first) {
                        val missedStep = candidate.original.bind(emptyMap()).steps.last()
                        val missed = missedStep.action as PlanAction.Tap
                        val originalTarget = missed.on as PlanSelector.Literal
                        val replacements = result.steps.filter { actual ->
                            candidate.apps.size == 1 &&
                                (plan.steps[actual.step - 1].action as? PlanAction.Tap)?.long == missed.long &&
                                actual.completed && !actual.skipped && actual.satisfiedExpect == missedStep.expect &&
                                actual.repairRegionAtDispatch != null && actual.repairRegionAtDispatch == originalTarget.within &&
                                actual.resolved?.let { matchesRepairTarget(originalTarget, it) } == true
                        }.map { it.step }.toSet()
                        // Keep the declared region and expectation in the repair. Labels from inside
                        // that region can change on replay; ordinary recording keeps the full receipt.
                        val repaired = if (replacements.isEmpty()) prepared else PhoneSkillScriptCompiler.prepareRun(plan,
                            result.copy(steps = result.steps.map { actual -> if (actual.step !in replacements) actual else
                                actual.copy(resolved = checkNotNull(actual.resolved).copy(within = originalTarget.within),
                                    observedPostconditions = PhoneSkillScriptCompiler.repairPostconditions(actual)) }))
                        candidate.plans = PhoneSkillScriptCompiler.appendPrepared(candidate.plans, repaired)
                        val tapped = replacements.isNotEmpty()
                        if (tapped && !candidate.hasReplacementTap) {
                            val from = maxOf(checkNotNull(start), checkNotNull(candidate.use.end))
                            val endCursor = checkNotNull(end)
                            val auxiliary = result.steps.flatMap { it.localActions }.mapNotNull { it.traceIndex }.toSet()
                            val kind = if (missed.long) PhoneTaskTrace.Action.LONG_TAP else PhoneTaskTrace.Action.TAP
                            // Match this recovery call's actual action interval, never the replay prefix
                            // or a local close dispatched while a read/wait was inspecting the page.
                            candidate.hasReplacementTap = trace.snapshot(owner)?.steps?.withIndex()?.any { (index, step) ->
                                index in from until endCursor && index !in auxiliary && step.action == kind &&
                                    step.receipt == PhoneTaskTrace.Receipt.RETURNED_OK
                            } == true
                        }
                    }
                    if (candidate.plans.any { it.record.rejection != null } ||
                        !PhoneSkillScriptCompiler.repairFits(candidate.original,
                            candidate.apps + candidate.use.read.name + candidate.use.read.fingerprint, run.plans, candidate.plans))
                        run.repair = null
                }
            }
        }
    }

    private fun matchesRepairTarget(original: PlanSelector.Literal, resolved: PlanSelector.Literal): Boolean {
        if (original.index != null || resolved.index != null || original.role.isNullOrBlank() ||
            original.role != resolved.role || original.text.isNullOrBlank() && original.desc.isNullOrBlank() ||
            original.text != null && original.text != resolved.text ||
            original.desc != null && original.desc != resolved.desc ||
            original.viewId != null && original.viewId != resolved.viewId) return false
        val region = original.within as? PlanSelector.Literal ?: return false
        val actualRegion = resolved.within as? PlanSelector.Literal ?: return false
        return identifiedRepairRegion(region) && identifiedRepairRegion(actualRegion) &&
            matchesRepairRegion(region, actualRegion)
    }

    private fun identifiedRepairRegion(region: PlanSelector.Literal): Boolean =
        region.index == null && (!region.text.isNullOrBlank() || !region.desc.isNullOrBlank() || !region.viewId.isNullOrBlank()) &&
            when (val parent = region.within) {
                null -> true
                is PlanSelector.Literal -> identifiedRepairRegion(parent)
                else -> false
            }

    private fun matchesRepairRegion(original: PlanSelector.Literal, resolved: PlanSelector.Literal): Boolean =
        (original.text == null || original.text == resolved.text) &&
            (original.desc == null || original.desc == resolved.desc) &&
            (original.viewId == null || original.viewId == resolved.viewId) &&
            (original.role == null || original.role == resolved.role) &&
            when (val parent = original.within) {
                null -> true
                is PlanSelector.Literal -> (resolved.within as? PlanSelector.Literal)?.let {
                    matchesRepairRegion(parent, it)
                } == true
                else -> false
            }

    @Synchronized fun complete(owner: PhoneTasks.Owner, epoch: Long, completion: String): Boolean {
        if (epoch != generation) return false
        val (key, run) = runs.entries.firstOrNull { it.value.owner == owner } ?: return false
        trace.complete(owner, completion == "completed")
        val snapshot = trace.snapshot(owner)
        trace.discard(PhoneTaskTrace.key(owner))
        val result = snapshot?.let {
            fun relevant(read: Read, index: Int, step: PhoneTaskTrace.Step) = index >= read.cursor && index < (read.end ?: it.steps.size) &&
                    step.action != PhoneTaskTrace.Action.OPEN_APP && step.receipt == PhoneTaskTrace.Receipt.RETURNED_OK &&
                        step.packageName in read.document.apps
            fun covered(index: Int) = run.covered.filter { range -> index >= range.use.start && index < range.end }
            val natural = run.reads.filter { read ->
                it.steps.withIndex().any { (index, step) -> relevant(read, index, step) && covered(index).isEmpty() }
            }
            val checkReplays = natural.isEmpty() && run.covered.isNotEmpty()
            val used = if (checkReplays) run.reads.filter { read ->
                it.steps.withIndex().any { (index, step) -> relevant(read, index, step) && covered(index).any { range ->
                    range.use.read.name == read.document.name && range.use.read.fingerprint == read.fingerprint
                } }
            } else natural
            val first = used.firstOrNull()?.fingerprint
            val ambiguous = used.any { read -> read.fingerprint != first }
            val followed = if (ambiguous) null else used.firstOrNull { read -> !read.suspended }
            // A suspended body can still explain a matching action, but cannot earn credit or seed a draft.
            val sawSuspended = run.reads.any { read -> read.suspended }
            val replayOnly = checkReplays && it.steps.withIndex().all { (index, step) ->
                step.action == PhoneTaskTrace.Action.OPEN_APP || step.receipt != PhoneTaskTrace.Receipt.RETURNED_OK ||
                    covered(index).isNotEmpty()
            }
            val outcome = when {
                completion == "user-stop" || !it.automatedOnly -> "void"
                completion == "completed" && !it.confirmationUnresolved && it.gap == null &&
                    it.steps.lastOrNull()?.receipt == PhoneTaskTrace.Receipt.RETURNED_OK -> "ok"
                else -> "void"
            }
            val coveredPlans = run.planCoverage && run.pendingPlans == 0 && run.planCalls > 0 &&
                run.plans.size == run.planCalls && run.planEnd == it.steps.size
            val repair = run.repair?.takeIf { candidate ->
                !sawSuspended && coveredPlans && run.planCalls > 1 && run.scriptStarts == 1 &&
                    outcome == "ok" && it.canLearn && candidate.hasReplacementTap &&
                    (it.steps.map { step -> step.packageName } +
                        candidate.plans.flatMap { plan -> plan.record.result.steps.map { step -> step.packageAfter } })
                        .all { pkg -> pkg != null && pkg in candidate.apps }
            }?.let { candidate -> Repair(candidate.use, candidate.original, candidate.apps,
                candidate.plans.map { plan -> plan.record }) }
            // Beyond the retained actions we cannot rule out use of a skill the model read.
            val ambiguousDraft = ambiguous || used.isEmpty() && it.gap == PhoneTaskTrace.Gap.ACTION_LIMIT &&
                (run.reads.isNotEmpty() || run.scriptStarts > 0)
            Drained(PhoneSkillOrigin(key.session, owner.taskId), it, followed?.document, ambiguousDraft, outcome, natural.isNotEmpty(),
                followed?.fingerprint, replayOnly, run.plans.map { prepared -> prepared.record },
                coveredPlans, repair, incompleteRead = sawSuspended && (followed == null || natural.isEmpty()))
        }
        run.plans = emptyList()
        run.repair = null
        run.drained.complete(result)
        return true
    }

    fun awaitFinish(key: Key, expectedEpoch: Long): Drained? {
        val run = synchronized(this) {
            if (generation != expectedEpoch) changedSkill()
            val entry = runs[key] ?: return null
            if (entry.claimed) return null
            entry.claimed = true
            if (entry.owner == null) entry.drained.complete(null)
            entry
        }
        try { return run.drained.get() }
        finally { synchronized(this) { runs.remove(key, run) } }
    }

    @Synchronized fun ticket(offer: Offer, expectedEpoch: Long): String {
        if (generation != expectedEpoch) changedSkill()
        if (offers.size >= PhoneTaskSessions.MAX_RUNS_PER_LAUNCH) invalidSkill("Too many outstanding draft requests.")
        return UUID.randomUUID().toString().also { offers[it] = offer }
    }

    @Synchronized fun take(id: String, expectedEpoch: Long): Offer? {
        if (generation != expectedEpoch) changedSkill()
        return offers.remove(id)
    }

    @Synchronized fun forgetOffers() = offers.clear()

    @Synchronized fun retire() {
        generation++
        for (run in runs.values) run.drained.complete(null)
        runs.clear()
        offers.clear()
        trace.clear()
    }
}
