package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.NativeReadObservation
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCandidate
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaitClock
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaiter
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources

/** Adapts the existing flat wire elements; missing description/value/window metadata stays unknown. */
internal object BackgroundRuntime {
    /** Older peers omit the attempt bit on an expired target or rejected scroll geometry. */
    fun stoppedBeforeWrite(code: String?, attempted: Any?, accepted: Any?): Boolean =
        accepted != true && (attempted == false || attempted == null &&
            (code == "inputNotDispatched" || code == "staleSnapshot"))

    data class Fact(val element: Element, val clickable: Boolean, val longClickable: Boolean, val focused: Boolean,
                    val dismissDescriptionSafe: Boolean = false,
                    val clippedSources: List<PhoneSkillClippedSources.Fact> = emptyList())

    fun supported(value: Any?): Boolean = value is Int && value == 1

    fun validRequest(op: String?, present: Boolean, value: Any?): Boolean = !present ||
        supported(value) && op in setOf(Proto.OP_TAP,
            Proto.OP_SCROLL, Proto.OP_KEY, Proto.OP_TEXT)

    fun firstMs(op: String): Long = when (op) {
        Proto.OP_CREATE, Proto.OP_LAUNCH -> 300L
        Proto.OP_TEXT -> 200L
        else -> 250L
    }

    /** Missing/partial/canvas evidence keeps the old allowance; it is not a new refusal. */
    fun changed(before: RuntimeFrame?, after: RuntimeFrame): Boolean =
        before != null && comparable(before) && comparable(after) && before.observationKeys != after.observationKeys

    fun same(before: RuntimeFrame, after: RuntimeFrame): Boolean =
        comparable(before) && comparable(after) && before.observationKeys == after.observationKeys

    private fun comparable(frame: RuntimeFrame): Boolean = frame.complete && !frame.snapshot.poorTree

    /** Only an already-required fresh baseline can add this refusal; no callback means no new read. */
    fun <T> beforeDispatch(wait: RuntimeWait?, read: () -> T?, frame: (T) -> RuntimeFrame,
                           publish: (T) -> ScreenSnapshot): ActionResult? {
        val accept = wait?.onBeforeDispatch ?: return null
        val captured = read()
        val fresh = captured?.let(frame)
        accept(fresh)
        if (fresh == null || !wait.shouldStopForSensitive(fresh.snapshot.hidden)) return null
        // The same capture gets a real public id through the driver's existing publication gate.
        return ActionResult(false, "当前应用隐藏了无障碍内容，没有继续操作；请交回用户。", // l10n:keep
            publish(checkNotNull(captured)))
    }

    fun frame(snapshot: ScreenSnapshot, facts: List<Fact>, complete: Boolean, hidden: Int,
              portrait: Boolean?, keyboardUp: Boolean?, singleWindow: Boolean = false,
              nativeRead: NativeReadObservation? = null): RuntimeFrame {
        val lists = mutableListOf<Element>()
        val elements = facts.map { fact ->
            val e = fact.element
            val native = BackgroundTargetMatch.reference(e)
            while (lists.lastOrNull()?.let { it.indent >= e.indent } == true) lists.removeAt(lists.lastIndex)
            val parent = lists.lastOrNull()?.id
            if (e.isScrollable) lists += e
            val fields = listOf(e.role, e.label, e.viewId.orEmpty(), e.bounds.toString(), e.region.name,
                e.indent.toString(), e.states.joinToString("\u0001"), e.isPassword.toString(),
                e.isSecretField.toString(), e.isEditable.toString(), e.isScrollable.toString(),
                fact.clickable.toString(), fact.longClickable.toString(), fact.focused.toString(), e.sensitive.toString())
            val observationKey = fields.joinToString("|") { "${it.length}:$it" }
            // Dismissal permission can be absent from a coordinate baseline without a page change.
            val key = (fields + fact.dismissDescriptionSafe.toString()).joinToString("|") { "${it.length}:$it" }
            // Match renderLine's public name; keep the wire text for safety checks and identity.
            ScreenElement(e.id, 0, e.packageName, e.id - 1,
                when { e.isEditable -> ElementKind.INPUT; e.isScrollable -> ElementKind.LIST; else -> ElementKind.ITEM },
                e.role, BackgroundTree.cap(e.label), e.label,
                e.bounds?.let { Box(it.left, it.top, it.right, it.bottom) } ?: Box(0, 0, 0, 0),
                fact.clickable, fact.longClickable, e.isEditable, e.isPassword, e.isSecretField,
                checkable = false, scroll = 0, horizontal = false, viewId = e.viewId, sensitiveWord = null,
                listId = parent, parentId = null, fingerprint = key, key = key, observationKey = observationKey,
                description = null, value = null, focused = e.isEditable && fact.focused,
                nativeSensitive = e.sensitive, enabled = "不可用" !in e.states, // l10n:keep native state matcher
                nativeDismissAllowed = singleWindow && fact.dismissDescriptionSafe,
                clippedSources = fact.clippedSources, selectorName = e.label,
                dispatchIdentity = native?.identity, dispatchIdentityCount = e.nativeIdentityCount ?: 0,
                dispatchCaptureComplete = e.nativeCaptureComplete)
        }
        // The wire selects one application window. Zero groups that window locally; it is not a native window id.
        val observed = nativeRead?.takeIf { !snapshot.hidden && it.elements.keys == facts.map { fact -> fact.element.id }.toSet() }
            ?.withValues(facts.associate { fact ->
                val e = fact.element
                e.id to NativeReadObservation.Value("background-own-v1", NativeReadObservation.digestFields(
                    listOf(e.role, e.label, e.isPassword, e.isSecretField, e.isEditable, e.isScrollable,
                        fact.clickable, fact.longClickable, fact.focused, e.states.size) + e.states))
            })
        val formatted = FormattedScreen(snapshot.text, elements, elements.count { it.label.isNotEmpty() },
            snapshot.poorTree, elements.map { it.key }.toSet(), hidden, nativeRead = observed)
        val keys = listOf(snapshot.packageName.orEmpty(), portrait.toString(), keyboardUp.toString()) +
            elements.map { it.observationKey }
        return RuntimeFrame(snapshot, formatted, keys,
            complete && hidden == 0 && !snapshot.hidden && snapshot.packageName != null,
            facts.any { it.element.isPassword || it.element.isSecretField },
            observationMetadataKeys = buildSet {
                if (portrait != null) add(Proto.PORTRAIT)
                if (keyboardUp != null) add(Proto.KEYBOARD_UP)
            })
    }

    data class Poll<T>(val value: T?, val waitMs: Long, val waitedFor: WaitedFor,
                       val candidates: List<PlanCandidate> = emptyList(),
                       val yieldedForLocalAction: Boolean = false)

    /** timeout_ms bounds a condition; unconditional settling only uses the call's budget. */
    fun postReadLimit(scope: RuntimeDriverWait.Scope, defaultMs: Long): Long =
        if (scope.request.condition != null) scope.limit(RuntimeDriverWait.DEFAULT_CONDITION_MS)
        else minOf(defaultMs, scope.request.remainingMs()).coerceAtLeast(0)

    /** The driver supplies its existing invalidation/error behavior for rejected observations. */
    fun <T> observation(value: T, ok: Boolean, code: String?, allowPending: Boolean, validate: () -> Unit): T? {
        if (allowPending && !ok && code == Proto.FRAME_NOT_READY) return null
        validate()
        return value
    }

    /** No event source exists on this wire: timed samples keep a constant event cursor. */
    fun <T> poll(initial: T?, timeoutMs: Long, remainingMs: () -> Long, nowMs: () -> Long,
                 sleep: (Long) -> Unit, cancelled: () -> Boolean, read: () -> T?,
                 condition: ((T) -> ConditionCheck)? = null, firstMs: Long = 250,
                 ready: (T) -> Boolean = { true }, same: (T, T) -> Boolean = { a, b -> a == b },
                 changed: (T) -> Boolean = { false },
                 yieldForLocalAction: ((T) -> Boolean)? = null,
                 settleWithoutCondition: Boolean = yieldForLocalAction == null,
                 refreshIncomplete: Boolean = false): Poll<T> {
        val started = nowMs()
        // Local-only cleanup inspects the already-returned postread without adding an observation or delay.
        if (condition == null && !settleWithoutCondition) {
            fun elapsed() = (nowMs() - started).coerceAtLeast(0)
            fun active() { if (cancelled() || remainingMs() <= 0) throw InterruptedException() }
            active()
            if (initial != null && elapsed() < timeoutMs && yieldForLocalAction?.invoke(initial) == true) {
                active()
                if (elapsed() < timeoutMs) return Poll(initial, elapsed(), WaitedFor.NONE, yieldedForLocalAction = true)
            }
            return Poll(initial, elapsed(), WaitedFor.NONE)
        }
        val deadline = started + timeoutMs
        val now = nowMs
        val clock = object : RuntimeWaitClock {
            override fun nowMs(): Long = now()
            override fun stamp() = RuntimeWaitClock.Stamp(0, started)
            override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
                if (cancelled()) throw InterruptedException()
                val duration = minOf(250L, (deadlineMs - nowMs()).coerceAtLeast(0), remainingMs())
                if (duration > 0) sleep(duration)
            }
        }
        var value = initial
        var lastValue = initial
        var firstRead = true
        var samplePending = false
        var checked: ConditionCheck? = null
        val result = RuntimeWaiter(clock).await<T?>(0, firstMs, firstMs, timeoutMs,
            cancelled = { cancelled() || remainingMs() <= 0 },
            read = {
                samplePending = firstRead && value != null
                if ((!firstRead || value == null) && nowMs() < deadline) {
                    value = read()
                    samplePending = value != null
                    if (value != null) lastValue = value
                }
                firstRead = false
                value
            },
            ready = { it != null && ready(it) },
            same = { a, b -> a != null && b != null && same(a, b) },
            changed = { it != null && changed(it) },
            expect = condition?.let { expected -> { current: T? ->
                checked = if (samplePending) current?.let(expected) ?: ConditionCheck.Pending else ConditionCheck.Pending
                samplePending = false
                checked != ConditionCheck.Pending
            } }, fixedFallback = true,
            yieldForLocalAction = yieldForLocalAction?.let { detect -> { current: T? ->
                current != null && detect(current)
            } }, refreshIncomplete = refreshIncomplete)
        // A missing sample cannot prove a condition or stability. Retain the last actual
        // observation only for the result, never as a replacement sample in the waiter.
        return Poll(lastValue, result.waitMs, result.waitedFor,
            (checked as? ConditionCheck.Ambiguous)?.candidates.orEmpty(), result.yieldedForLocalAction)
    }
}
