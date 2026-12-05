package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat

/** A read-only match on the observe request's own full native tree; never a dispatch receipt. */
internal object BackgroundObserveTarget {
    sealed interface Result {
        data class Found(val index: Int) : Result
        data object Missing : Result
        data class Ambiguous(val count: Int, val previousCount: Int? = null,
                             val incomplete: Boolean = false) : Result
        data class Replaced(val label: String) : Result
        data class Omitted(val index: Int) : Result
    }

    fun request(target: PhoneAppIdentity, element: Element, original: List<Element>): Map<String, Any?>? {
        if (element.packageName != null && element.packageName != target.packageName) return null
        val fields = BackgroundTargetMatch.request(element, original) + mapOf(
            Proto.PKG to target.packageName, Proto.TARGET_UID to target.uid, Proto.OBSERVE_TARGET_VERSION to 1)
        return fields.takeIf { validRequest(Proto.OP_OBSERVE, true, it::get) }
    }

    fun validRequest(op: String?, present: Boolean, value: (String) -> Any?): Boolean {
        if (!present) return true
        if (op != Proto.OP_OBSERVE || value(Proto.OBSERVE_TARGET_VERSION) != 1) return false
        val pkg = value(Proto.PKG) as? String ?: return false
        if (pkg.isBlank() || TargetIdentity.requested(pkg, value(Proto.TARGET_UID)) == null) return false
        val element = value(Proto.ELEMENT) as? Int ?: return false
        val count = value(Proto.EXPECT_MATCH_COUNT) as? Int ?: return false
        val complete = value(Proto.EXPECT_CAPTURE_COMPLETE) as? Int ?: return false
        if (element !in 1..600 || count !in 1..600 || complete !in 0..1) return false
        val viewId = value(Proto.EXPECT_VIEW_ID)
        if (viewId != null && viewId !is String) return false
        return BackgroundTargetMatch.expected(value) != null
    }

    /** Ordinary native reads retain the existing same-package rule when the observed uid is unreadable. */
    fun sourceMatches(target: PhoneAppIdentity, value: (String) -> Any?): Boolean {
        val pkg = value(Proto.PKG)
        val uid = value(Proto.TARGET_UID)
        return TargetIdentity.supported(value(Proto.TARGET_IDENTITY_VERSION)) && pkg is String && pkg.isNotBlank() &&
            (uid == null || uid is Int && uid >= 0) && TargetIdentity.sameApp(pkg, uid as? Int, target)
    }

    /** Match before output truncation; only the final result is projected onto the emitted prefix. */
    fun resolve(value: (String) -> Any?, shownPackage: String?, shownUid: Int?, current: List<Element>,
                complete: Boolean, emittedCount: Int): Result {
        if (!validRequest(Proto.OP_OBSERVE, true, value)) return Result.Missing
        val expected = checkNotNull(TargetIdentity.requested(value(Proto.PKG) as String, value(Proto.TARGET_UID)))
        if (!TargetIdentity.sameApp(shownPackage, shownUid, expected)) return Result.Missing
        return when (val matched = BackgroundTargetMatch.resolve(value, current, complete)) {
            is DispatchTargetMatch.Result.Found -> if (matched.target.id <= emittedCount)
                Result.Found(matched.target.id) else Result.Omitted(matched.target.id)
            DispatchTargetMatch.Result.Missing -> Result.Missing
            is DispatchTargetMatch.Result.Ambiguous -> Result.Ambiguous(matched.count, matched.previousCount, matched.incomplete)
            is DispatchTargetMatch.Result.Replaced -> Result.Replaced(matched.label)
        }
    }

    fun encode(result: Result): Map<String, Any> = linkedMapOf<String, Any>(Proto.OBSERVE_TARGET_VERSION to 1).apply {
        when (result) {
            is Result.Found -> { put(Proto.OBSERVE_TARGET_RESULT, "found"); put(Proto.OBSERVE_TARGET_INDEX, result.index) }
            Result.Missing -> put(Proto.OBSERVE_TARGET_RESULT, "missing")
            is Result.Omitted -> { put(Proto.OBSERVE_TARGET_RESULT, "omitted"); put(Proto.OBSERVE_TARGET_INDEX, result.index) }
            is Result.Ambiguous -> {
                put(Proto.OBSERVE_TARGET_RESULT, "ambiguous")
                put(Proto.OBSERVE_TARGET_COUNT, result.count)
                put(Proto.OBSERVE_TARGET_INCOMPLETE, result.incomplete)
                result.previousCount?.let { put(Proto.OBSERVE_TARGET_PREVIOUS_COUNT, it) }
            }
            is Result.Replaced -> {
                put(Proto.OBSERVE_TARGET_RESULT, "replaced")
                put(Proto.OBSERVE_TARGET_REPLACED_LABEL, ScreenFormat.clip(result.label, 30))
            }
        }
    }

    /** A missing/old/malformed receipt never grants an index or falls back to the previous one. */
    fun decode(value: (String) -> Any?): Result? {
        if (value(Proto.OBSERVE_TARGET_VERSION) != 1) return null
        val emitted = (value(Proto.COUNT) as? Int)?.takeIf { it in 0..600 } ?: return null
        return when (value(Proto.OBSERVE_TARGET_RESULT)) {
            "found" -> (value(Proto.OBSERVE_TARGET_INDEX) as? Int)?.takeIf { it in 1..emitted }?.let(Result::Found)
            "omitted" -> (value(Proto.OBSERVE_TARGET_INDEX) as? Int)?.takeIf { it > emitted && it <= 600 }?.let(Result::Omitted)
            "missing" -> Result.Missing
            "ambiguous" -> {
                val count = (value(Proto.OBSERVE_TARGET_COUNT) as? Int)?.takeIf { it in 0..600 } ?: return null
                val incomplete = value(Proto.OBSERVE_TARGET_INCOMPLETE) as? Boolean ?: return null
                val previous = value(Proto.OBSERVE_TARGET_PREVIOUS_COUNT)
                if (previous != null && (previous !is Int || previous !in 2..600)) return null
                Result.Ambiguous(count, previous as? Int, incomplete)
            }
            "replaced" -> (value(Proto.OBSERVE_TARGET_REPLACED_LABEL) as? String)?.let(Result::Replaced)
            else -> null
        }
    }

    fun refusal(result: Result, label: String): String = when (result) {
        Result.Missing -> DispatchTargetMatch.refusal(DispatchTargetMatch.Result.Missing, label)
        is Result.Ambiguous -> DispatchTargetMatch.refusal(
            DispatchTargetMatch.Result.Ambiguous(result.count, previousCount = result.previousCount, incomplete = result.incomplete), label)
        is Result.Replaced -> DispatchTargetMatch.refusal(DispatchTargetMatch.Result.Replaced(result.label), label)
        is Result.Omitted -> "目标在本次屏幕输出范围之外，没有收集；请按新屏幕重新选择。" // l10n:keep agent collect result
        is Result.Found -> error("A matched visible target has no refusal")
    }
}
