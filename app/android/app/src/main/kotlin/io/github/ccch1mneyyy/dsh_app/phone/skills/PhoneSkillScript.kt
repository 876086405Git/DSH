package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanParser
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import java.util.Collections

/** A data-only plan template. Only explicit parameter objects are substituted at invocation. */
internal class PhoneSkillScript private constructor(
    private val document: Map<String, Any?>,
    val revision: Int,
    val parameters: List<Parameter>,
    val steps: List<Map<String, Any?>>,
    val apps: List<App>,
) {
    /** Empty means no observed field name; editing preserves legacy nonempty labels. */
    data class Parameter(val name: String, val label: String)
    data class App(val packageName: String, val version: Long? = null, val signature: String? = null) {
        fun toMap(): Map<String, Any?> = buildMap {
            put("package", packageName)
            version?.let { put("version", it) }
            signature?.let { put("signature", it) }
        }
    }

    fun toMap(): Map<String, Any?> = document

    /** Editing boundary. Keep the older file reader compatible with already saved parameter names. */
    fun renameParameter(parameter: String, newName: String): PhoneSkillScript {
        require(newName.isNotEmpty() && newName.all { it.isLetterOrDigit() || it == '_' }) {
            "Invalid script parameter name."
        }
        require(parameters.any { it.name == parameter }) { "Script parameter does not exist." }
        require(parameters.none { it.name != parameter && it.name == newName }) { "Script parameter name is already used." }
        if (parameter == newName) return this
        fun rename(value: Any?): Any? = when (value) {
            is Map<*, *> -> if (value.keys == setOf("parameter")) {
                if (value["parameter"] == parameter) mapOf("parameter" to newName) else value
            } else value.entries.associate { it.key as String to rename(it.value) }
            is List<*> -> value.map(::rename)
            else -> value
        }
        return parse(document + mapOf("steps" to rename(steps), "parameters" to parameters.map {
            mapOf("name" to if (it.name == parameter) newName else it.name, "label" to it.label)
        }))
    }

    fun bind(values: Map<String, String>): PhonePlan {
        require(values.keys == parameters.map { it.name }.toSet()) { "Script parameters do not match." }
        fun fill(value: Any?): Any? = when (value) {
            is Map<*, *> -> if (value.keys == setOf("parameter")) values.getValue(value["parameter"] as String)
                else value.entries.associate { it.key as String to fill(it.value) }
            is List<*> -> value.map(::fill)
            else -> value
        }
        val plan = mutableMapOf("steps" to fill(steps))
        if ("screen" in document) plan["screen"] = document["screen"]
        return PhonePlanParser.parseExact(plan)
    }

    companion object {
        const val MAX_DEPTH = 16
        const val MAX_BYTES = PhoneTaskTrace.MAX_BYTES

        /** File boundary: metadata and parameter references belong here; plan grammar belongs to core. */
        fun parse(raw: Map<*, *>): PhoneSkillScript {
            val document = objectValue(freeze(raw, 0))
            keys(document, setOf("version", "revision", "steps", "parameters", "apps"), setOf("screen"))
            require(integer(document["version"]) == 1L) { "Unsupported script version." }
            val revision = integer(document["revision"])
            require(revision in 1..Int.MAX_VALUE.toLong()) { "Invalid script revision." }
            val parameters = list(document["parameters"]).map {
                val p = objectValue(it)
                keys(p, setOf("name", "label"))
                Parameter(string(p["name"]), string(p["label"]))
            }
            val names = parameters.map { it.name }.toSet()
            require(names.size == parameters.size && names.none { it.isBlank() || it.any(Char::isISOControl) }) {
                "Invalid script parameter names."
            }
            val steps = list(document["steps"]).map(::objectValue)
            val used = linkedSetOf<String>()
            fun references(value: Any?) {
                when (value) {
                    is Map<*, *> -> if ("parameter" in value) {
                        keys(value, setOf("parameter"))
                        val name = string(value["parameter"])
                        require(name in names) { "Unknown script parameter." }
                        used += name
                    } else value.values.forEach(::references)
                    is List<*> -> value.forEach(::references)
                }
            }
            references(steps)
            require(used == names) { "Unused script parameter." }
            val apps = list(document["apps"]).map {
                val app = objectValue(it)
                keys(app, setOf("package"), setOf("version", "signature"))
                val pkg = string(app["package"])
                require(PhoneTaskTrace.safePackage(pkg) != null) { "Invalid script app metadata." }
                val version = if ("version" in app) integer(app["version"]).also {
                    require(it >= 0) { "Invalid app version." }
                } else null
                App(pkg, version, if ("signature" in app) string(app["signature"]) else null)
            }
            require(apps.map { it.packageName }.distinct().size == apps.size) { "Duplicate script app metadata." }
            require(Json.write(document).toByteArray(Charsets.UTF_8).size <= MAX_BYTES) { "Script is too large." }
            val script = PhoneSkillScript(document, revision.toInt(), immutable(parameters), immutable(steps), immutable(apps))
            val plan = script.bind(names.associateWith { "parameter" })
            replayable(plan)
            for ((index, step) in plan.steps.withIndex()) if (step.action is PlanAction.Type) {
                require((steps[index]["text"] as? Map<*, *>)?.keys == setOf("parameter")) {
                    "Script input must be a parameter."
                }
            }
            return script
        }

        /** A previously observed screen/id is never a reusable locator. This is replay semantics. */
        private fun replayable(plan: PhonePlan) {
            fun selector(value: PlanSelector?) {
                when (value) {
                    is PlanSelector.Id -> throw IllegalArgumentException("Script selectors must be literal.")
                    is PlanSelector.Literal -> selector(value.within)
                    null -> Unit
                }
            }
            fun condition(value: PlanCondition?) {
                when (value) {
                    is PlanCondition.Exists -> selector(value.selector)
                    is PlanCondition.Gone -> selector(value.selector)
                    is PlanCondition.TextEquals -> selector(value.selector)
                    is PlanCondition.AnyOf -> value.conditions.forEach(::condition)
                    is PlanCondition.AllOf -> value.conditions.forEach(::condition)
                    is PlanCondition.App, PlanCondition.Changed, null -> Unit
                }
            }
            for (step in plan.steps) {
                when (val action = step.action) {
                    is PlanAction.Tap -> selector(action.on)
                    is PlanAction.Type -> selector(action.on)
                    is PlanAction.Scroll -> selector(action.on)
                    is PlanAction.Collect -> selector(action.on)
                    is PlanAction.Wait -> condition(action.until)
                    is PlanAction.Open, is PlanAction.Key, PlanAction.Read -> Unit
                }
                condition(step.expect)
            }
        }

        private fun freeze(value: Any?, depth: Int): Any? {
            require(depth <= MAX_DEPTH) { "Script is nested too deeply." }
            return when (value) {
                is Map<*, *> -> Collections.unmodifiableMap(value.entries.associate {
                    string(it.key) to freeze(it.value, depth + 1)
                })
                is List<*> -> immutable(value.map { freeze(it, depth + 1) })
                is String, is Boolean, is Int, is Long, null -> value
                else -> throw IllegalArgumentException("Invalid script value.")
            }
        }
        @Suppress("UNCHECKED_CAST")
        private fun objectValue(value: Any?): Map<String, Any?> =
            value as? Map<String, Any?> ?: throw IllegalArgumentException("Expected a script object.")
        private fun string(value: Any?): String = value as? String ?: throw IllegalArgumentException("Expected script text.")
        private fun list(value: Any?): List<*> = value as? List<*> ?: throw IllegalArgumentException("Expected a script list.")
        private fun integer(value: Any?): Long = when (value) {
            is Int -> value.toLong()
            is Long -> value
            else -> throw IllegalArgumentException("Expected a script integer.")
        }
        private fun keys(value: Map<*, *>, required: Set<String>, optional: Set<String> = emptySet()) {
            require(value.keys.containsAll(required) && value.keys.all { it in required || it in optional }) { "Invalid script fields." }
        }
        private fun <T> immutable(values: List<T>): List<T> = Collections.unmodifiableList(ArrayList(values))
    }
}
