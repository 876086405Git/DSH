package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.WriteKind
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*

/** Carries the invocation's literal and existing confirmation facts to the native read. */
internal object BackgroundDispatchTarget {
    data class Confirmation(val reason: String, val packageName: String?, val targetProjection: String)
    data class Authorization(val target: TargetInfo, val confirmation: Confirmation?)

    private fun targetFields(value: TargetInfo): Map<String, Any?> = with(value) {
        linkedMapOf<String, Any?>("screen" to screenId, "id" to elementId, "role" to role, "label" to label,
            "package" to packageName, "app" to appLabel, "password" to isPassword,
            "secret" to isSecretField, "editable" to isEditable, "viewId" to viewId, "inputLabel" to inputLabel,
            "search" to isSearchField).apply {
            value.selectorRecordable?.let { put("selectorRecordable", it) }
            value.selectorResolved?.let { put("selectorResolved", it.publicLiteral().toJson()) }
            value.selectorResolvedRecordable?.let { put("selectorResolvedRecordable", it) }
            if (value.selectorResolved != null) put("selectorReadPackages", value.selectorReadPackages.toList())
        }
    }

    private fun targetFields(raw: Any?): TargetInfo? {
        val value = raw as? Map<*, *> ?: return null
        val id = (value["id"] as? Long)?.takeIf { it in 1L..Int.MAX_VALUE.toLong() }?.toInt() ?: return null
        return TargetInfo(value["screen"] as? String ?: return null, id,
            value["role"] as? String ?: return null, value["label"] as? String ?: return null,
            value["package"] as? String, value["app"] as? String,
            value["password"] as? Boolean ?: return null, value["secret"] as? Boolean ?: return null,
            value["editable"] as? Boolean ?: return null, value["viewId"] as? String, value["inputLabel"] as? String,
            isSearchField = value["search"] as? Boolean ?: false,
            selectorRecordable = value["selectorRecordable"] as? Boolean,
            selectorResolved = runCatching { value["selectorResolved"]?.let(::literal) }.getOrNull(),
            selectorResolvedRecordable = value["selectorResolvedRecordable"] as? Boolean,
            selectorReadPackages = (value["selectorReadPackages"] as? List<*>)?.filterIsInstance<String>()
                ?.filter { it.isNotBlank() && it.length <= 255 }?.toSet().orEmpty())
    }

    fun target(value: TargetInfo): String = Json.write(targetFields(value))
    fun target(encoded: String): TargetInfo? = runCatching { targetFields(Json.parse(encoded)) }.getOrNull()

    fun candidates(values: List<PlanCandidate>): String = Json.write(values.map { it.toJson() })
    fun candidates(encoded: String?): List<PlanCandidate> = runCatching {
        if (encoded == null) return emptyList()
        val values = Json.parse(encoded) as? List<*> ?: return emptyList()
        values.map { raw ->
            val value = raw as? Map<*, *> ?: return emptyList()
            val id = (value["id"] as? Long)?.takeIf { it in 1L..Int.MAX_VALUE.toLong() }?.toInt()
                ?: return emptyList()
            PlanCandidate(id, value["text"] as? String ?: return emptyList(),
                value["role"] as? String ?: return emptyList(), value["region"] as? String)
        }
    }.getOrDefault(emptyList())

    /** Only an explicit native absence before any input can skip an optional numbered step. */
    fun missing(value: (String) -> Any?): Boolean = value(Proto.OK) == false &&
        value(Proto.ERROR) == "targetMatchRefused" && value(Proto.DISPATCH_TARGET_MISSING) == true &&
        value(Proto.ACTION_ATTEMPTED) == false && value(Proto.ACCEPTED) == null

    /** Only the explicit pre-input reply may return to the host's existing confirmation path. */
    fun recheck(value: (String) -> Any?): Boolean = value(Proto.OK) == false &&
        value(Proto.ERROR) == "dispatchTargetRecheck" && value(Proto.DISPATCH_TARGET_RECHECK) == 1 &&
        value(Proto.ACTION_ATTEMPTED) == false && value(Proto.ACCEPTED) == null &&
        (value(Proto.DISPATCH_TARGET_INDEX) as? Int)?.let { it > 0 } == true

    /** A successful response must acknowledge the requested dispatch-target check. */
    fun acknowledged(value: (String) -> Any?, screenId: String): Boolean {
        if (value(Proto.DISPATCH_TARGET_RECHECK) != 0) return false
        val actual = (value(Proto.DISPATCH_TARGET_FACTS) as? String)?.let(::target) ?: return false
        return actual.screenId == screenId && actual.elementId == value(Proto.DISPATCH_TARGET_INDEX)
    }

    fun selector(value: PlanSelector.Literal): String {
        val bindings = mutableListOf<Any?>()
        var current: PlanSelector.Literal? = value
        while (current != null) {
            bindings += current.bound?.toJson()
            current = current.within as? PlanSelector.Literal
        }
        return Json.write(mapOf("on" to value.toJson(), "bindings" to bindings))
    }

    private fun literal(raw: Any?): PlanSelector.Literal? =
        (PhonePlanParser.parse(mapOf("screen" to "background", "steps" to listOf(mapOf("do" to "tap", "on" to raw))))
            .steps.single().action as? PlanAction.Tap)?.on as? PlanSelector.Literal

    fun selector(encoded: String): PlanSelector.Literal? = runCatching {
        val data = Json.parse(encoded) as? Map<*, *> ?: return null
        val public = literal(data["on"]) ?: return null
        val bindings = data["bindings"] as? List<*> ?: return null
        if (bindings.size !in 1..PhonePlanParser.MAX_DEPTH) return null
        fun restore(value: PlanSelector.Literal, depth: Int): PlanSelector.Literal {
            require(depth < bindings.size)
            val parent = (value.within as? PlanSelector.Literal)?.let { restore(it, depth + 1) }
            if (parent == null) require(depth == bindings.lastIndex)
            val bound = bindings[depth]?.let { literal(it) ?: error("Invalid bound selector") }
            return value.copy(within = parent, bound = bound)
        }
        restore(public, 0)
    }.getOrNull()

    fun authorization(value: DispatchTargetAuthorization): String = Json.write(mapOf(
        "target" to targetFields(value.target),
        "confirmation" to value.confirmation?.let { mapOf("reason" to it.reason,
            "package" to it.packageName, "projection" to it.targetProjection) },
    ))

    fun authorization(encoded: String): Authorization? = runCatching {
        val data = Json.parse(encoded) as? Map<*, *> ?: return null
        val observed = targetFields(data["target"]) ?: return null
        val confirmation = data["confirmation"]?.let { raw ->
            val value = raw as? Map<*, *> ?: return null
            Confirmation(value["reason"] as? String ?: return null, value["package"] as? String,
                value["projection"] as? String ?: return null)
        }
        Authorization(observed, confirmation)
    }.getOrNull()

    /** Only a changed existing gate is handed back. Ordinary target motion needs no round trip. */
    fun needsPolicy(kind: WriteKind, current: TargetInfo, previous: Authorization, allowSecret: Boolean,
                    typed: String? = null): Boolean {
        if (kind == WriteKind.SCROLL) return current.packageName != previous.target.packageName
        val secret = SafetyRules.isSecretTarget(current)
        if (secret && !allowSecret) return true
        if (current.packageName != previous.target.packageName) return true
        if (kind == WriteKind.TAP || kind == WriteKind.LONG_TAP) {
            val word = SafetyRules.sensitiveWord(current.label, current.viewId)
            if (word != null && word != SafetyRules.sensitiveWord(previous.target.label, previous.target.viewId)) return true
        }
        val confirmation = previous.confirmation ?: return false
        val projection = current.label.takeIf { it.isNotBlank() }?.let { "label:" + SafetyRules.quoteText(it, 30) }
            ?: "role:" + current.role
        return current.packageName != confirmation.packageName || projection != confirmation.targetProjection ||
            kind == WriteKind.TYPE && typed != SafetyRules.MASK && secret != SafetyRules.isSecretTarget(previous.target)
    }
}
