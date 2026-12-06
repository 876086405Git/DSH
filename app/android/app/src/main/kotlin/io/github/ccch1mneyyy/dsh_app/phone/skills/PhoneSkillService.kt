package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.SafetyGate
import java.io.IOException

/** Native channel projections and the smaller, engine-only proposal/observation protocol. */
internal class PhoneSkillService(
    private val runs: PhoneSkillRuns,
    private val learn: () -> Boolean,
    private val setLearn: (Boolean) -> Unit,
    private val english: () -> Boolean,
    private val template: () -> String,
    private val event: (Map<String, Any?>) -> Unit,
    private val currentApps: (Set<String>) -> List<PhoneSkillScript.App> = { emptyList() },
    private val readRefusal: (String) -> SafetyGate.Verdict.Refuse? = {
        throw PhoneSkillProblem("unavailable", "Phone control is unavailable.")
    },
) {
    fun ui(method: String, args: Map<*, *>, store: PhoneSkillStore): Map<String, Any?> = when (method) {
        "skills.list" -> store.list().toMap(learn())
        "skills.get" -> store.get(args.string("name")).toMap()
        "skills.previewImport" -> store.previewImport(args.string("markdown")).let {
            mapOf("name" to it.name, "display" to it.display, "description" to it.description,
                "whenToUse" to it.whenToUse, "apps" to it.apps, "sections" to it.sections)
        }
        "skills.importMarkdown" -> store.importMarkdown(args.string("markdown")).toMap()
        "skills.setLearn" -> {
            val on = args["on"] as? Boolean ?: invalidSkill("on")
            setLearn(on)
            if (!on) runs.forgetOffers()
            mapOf("learn" to on)
        }
        "skills.accept" -> try {
            store.accept(args.string("draftId"), args.sections("edited"), args.optionalString("acceptedFingerprint")).toMap()
        } catch (error: AcceptedSkillWriteException) {
            mapOf("error" to "io", "detail" to "Phone skill storage is unavailable.",
                "acceptedFingerprint" to error.fingerprint)
        }
        "skills.discard" -> { store.discard(args.string("draftId")); emptyMap() }
        "skills.save" -> store.save(args.string("name"), args.optionalString("display"),
            args.optionalString("description"), args.optionalString("whenToUse"), args.sections("sections"),
            args.sections("sectionEdits")).toMap()
        "skills.removeScript" -> store.removeScript(args.string("name")).toMap()
        "skills.renameScriptParameter" -> {
            val target = if ("expectedTarget" in args) args["expectedTarget"] as? Map<*, *>
                ?: invalidSkill("expectedTarget") else null
            store.renameScriptParameter(args.string("name"), args.string("parameter"), args.string("newName"), target).toMap()
        }
        "skills.setEnabled" -> store.setEnabled(args.string("name"), args["on"] as? Boolean ?: invalidSkill("on")).toMap()
        "skills.restore" -> {
            val expected = if ("expectedVersion" in args) {
                when (val at = args["expectedVersion"]) {
                    is Int -> at.toLong()
                    is Long -> at
                    else -> invalidSkill("expectedVersion")
                }.takeIf { it >= 0 } ?: invalidSkill("expectedVersion")
            } else null
            store.restore(args.string("name"), expected).toMap()
        }
        "skills.delete" -> { store.delete(args.string("name")); emptyMap() }
        else -> invalidSkill("Unknown skill method.")
    }

    fun runKey(args: Map<*, *>): PhoneSkillRuns.Key {
        if (args["runLifecycle"] != 1L) invalidSkill("runLifecycle")
        fun id(field: String): String = args.string(field).takeIf { it.length in 1..256 && it.none(Char::isISOControl) }
            ?: invalidSkill(field)
        return PhoneSkillRuns.Key(id("sessionId"), id("runId"))
    }

    fun engine(args: Map<*, *>, store: PhoneSkillStore, epoch: Long, drained: PhoneSkillRuns.Drained?): Map<String, Any?> {
        if (runs.epoch() != epoch) changedSkill()
        return when (args["op"]) {
            "catalog" -> {
                val skills = store.list().skills
                mapOf("learn" to learn(), "skills" to skills.map(::row),
                    "quarantined" to store.quarantined(skills.map { it.document.name }.toSet()))
            }
            "get" -> store.get(args.string("name")).let { row(it) + ("body" to it.body) }
            "knowledge" -> {
                val pkg = PhoneTaskTrace.safePackage(args.string("package")) ?: invalidSkill("package")
                fun checkRead() { readRefusal(pkg)?.let { throw PhoneSkillProblem("denied", it.message) } }
                checkRead()
                val knowledge = store.knowledge(pkg)
                checkRead()
                knowledge
            }
            "read" -> {
                val key = runKey(args)
                val reads = args["reads"] as? List<*> ?: invalidSkill("reads")
                val suspended = mutableListOf<String>()
                val docs = reads.map { value ->
                    val ref = value as? Map<*, *> ?: invalidSkill("reads")
                    val skill = store.get(ref.string("name"))
                    if (skill.readFingerprint != ref.string("fingerprint")) changedSkill()
                    if (skill.status.state == "suspended") suspended += skill.document.name
                    skill
                }
                runs.readSaved(key, docs, epoch)
                if (suspended.isEmpty()) emptyMap() else mapOf("suspended" to suspended)
            }
            "finish" -> {
                if (args["observationComplete"] != true || drained?.incompleteRead == true) return skippedDraft("observationIncomplete")
                val completed = drained ?: return skippedDraft("noRun")
                // These actions belong to exact prepared scripts, including uncertain accounting.
                // Keep their followed identity; clearing it would incorrectly create another draft.
                // Uncovered app opens alone do not count as natural use or start a new draft,
                // even when the replay turn meets the learning threshold. Ordinary opens
                // without a replay keep the normal draft path below.
                if (completed.replayOnly) {
                    repairTerminal(completed, store, args["draft"] == true)
                    return skippedDraft("replayOnly")
                }
                val followed = completed.followed
                if (followed != null) {
                    if (!completed.hasNaturalUse) {
                        repairTerminal(completed, store, args["draft"] == true)
                        return skippedDraft("followed")
                    }
                    val result = store.record(followed.name, completed.outcome, followed, completed.followedFingerprint)
                    publishOutcome(completed.from, result)
                    repairTerminal(completed, store, args["draft"] == true)
                    return skippedDraft("followed")
                }
                if (repairTerminal(completed, store, args["draft"] == true)) return skippedDraft("repair")
                val skipped = when {
                    completed.ambiguous -> "ambiguous"
                    args["draft"] != true -> "draftFlag"
                    !learn() -> "learnOff"
                    else -> completed.trace.textDraftSkip
                }
                if (skipped != null) return skippedDraft(skipped)
                val listing = store.list()
                val targets = linkedMapOf<String, PhoneSkillDrafter.Target>()
                for (draft in listing.drafts) {
                    targets.getOrPut(draft.document.name) {
                        PhoneSkillDrafter.Target(draft.document, draft.targetSnapshot())
                    }
                }
                for (skill in listing.skills) {
                    if (skill.status.state == "suspended") continue
                    targets.getOrPut(skill.document.name) {
                        PhoneSkillDrafter.Target(skill.document, skill.targetSnapshot())
                    }
                }
                val request = PhoneSkillDrafter.prepare(template(), english(), completed.trace, targets.values.toList())
                    ?: return skippedDraft("prepare")
                val script = if (completed.outcome == "ok" && completed.trace.canLearn && completed.planCoverageComplete) {
                    val packages = (completed.trace.steps.mapNotNull { it.packageName } +
                        completed.plans.flatMap { it.result.steps.mapNotNull { step -> step.packageAfter } }).toSet()
                    (PhoneSkillScriptCompiler.compilePrepared(completed.trace, completed.plans, currentApps(packages)) as?
                        PhoneSkillScriptCompiler.Result.Ready)?.script?.toMap()
                } else null
                val reply = mutableMapOf<String, Any?>("ticket" to runs.ticket(PhoneSkillRuns.Offer(completed.from, request, script), epoch),
                    "prompt" to request.prompt)
                if (script != null) rememberKnowledge(completed, store)?.let { reply["knowledgeError"] = it }
                reply
            }
            "offer" -> {
                val offer = runs.take(args.string("ticket"), epoch) ?: changedSkill()
                val response = args["response"] ?: return skippedDraft("released")
                if (!learn()) return skippedDraft("learnOff")
                val proposal = offer.request.parse(response as? String ?: invalidSkill("response")) ?: return skippedDraft("modelSkip")
                val draft = store.putDraft(proposal.document, offer.from, proposal.target, script = offer.script)
                event(mapOf("type" to "skillDraft", "draft" to draft.toMap()))
                emptyMap()
            }
            else -> invalidSkill("Unknown skill operation.")
        }
    }

    fun publishOutcome(from: PhoneSkillOrigin, result: PhoneSkillResult) {
        result.change?.let { change -> event(mapOf("type" to "skillOutcome", "name" to result.skill.document.name,
            "display" to result.skill.document.display, "state" to result.skill.status.state, "change" to change,
            "from" to from.toMap())) }
    }

    private fun repairTerminal(completed: PhoneSkillRuns.Drained, store: PhoneSkillStore, draft: Boolean): Boolean {
        val repair = completed.repair ?: return false
        // The original worker may confirm the miss after drain. Do not snapshot this bit at drain,
        // and do not consult task.isCurrent after normal successful task completion.
        if (!draft || !learn() || completed.ambiguous || !repair.use.accountingConfirmed) return true
        val script = PhoneSkillScriptCompiler.compileRepair(completed.trace, repair.original,
            repair.plans, currentApps(repair.apps.toSet())) ?: return false
        try {
            store.repairScript(repair.use.read, script)
        } catch (_: PhoneSkillProblem) {
            // The approved pair changed while this task ran. Keep the task's original accounting.
        } catch (_: IOException) {
            // Publication may have committed before its mirror failed. Never retry this write.
        }
        return true
    }

    private fun rememberKnowledge(completed: PhoneSkillRuns.Drained, store: PhoneSkillStore): String? = try {
        val observed = mutableMapOf<String, MutableList<PhoneSkillPageKnowledge.Group>>()
        val closedControls = mutableMapOf<String, MutableList<String>>()
        val limited = completed.plans.any { it.knowledgeLimited }
        for (record in completed.plans) {
            val receipts = record.result.steps.associateBy { it.step }
            for ((index, step) in checkNotNull(record.script).steps.withIndex()) {
                val receipt = receipts[index + 1] ?: continue
                val pkg = receipt.packageAfter ?: continue
                val group = PhoneSkillPageKnowledge.project(record.screen.name.lowercase(), step["expect"],
                    receipt.witnessedPageLeaves) ?: continue
                observed.getOrPut(pkg) { mutableListOf() } += group
            }
            if (!limited) for (control in record.closedControls) {
                val dispatch = completed.trace.steps.getOrNull(control.traceIndex) ?: continue
                if (dispatch.action != PhoneTaskTrace.Action.TAP || dispatch.receipt != PhoneTaskTrace.Receipt.RETURNED_OK ||
                    dispatch.screen != record.screen || dispatch.packageName != control.packageName) continue
                closedControls.getOrPut(control.packageName) { mutableListOf() } += control.label
            }
        }
        // A limit in the optional close table does not discard this task's valid page groups.
        store.rememberKnowledge(observed, closedControls)
        if (limited) "limit" else null
    } catch (problem: PhoneSkillProblem) { problem.code
    } catch (_: IOException) { "io"
    } catch (_: IllegalArgumentException) { "invalid"
    } catch (_: IllegalStateException) { "invalid" }

    private fun skippedDraft(reason: String) = mapOf("draftSkipped" to reason)

    private fun row(skill: PhoneSkillSaved) = skill.toMap(false) + mapOf(
        "fingerprint" to skill.fingerprint, "readFingerprint" to skill.readFingerprint)
    private fun Map<*, *>.string(key: String) = this[key] as? String ?: invalidSkill(key)
    private fun Map<*, *>.optionalString(key: String): String? = if (containsKey(key)) string(key) else null
    private fun Map<*, *>.sections(key: String): Map<String, String>? {
        if (!containsKey(key)) return null
        val fields = this[key] as? Map<*, *> ?: invalidSkill(key)
        return fields.entries.associate {
            (it.key as? String ?: invalidSkill(key)) to (it.value as? String ?: invalidSkill(key))
        }
    }
}
