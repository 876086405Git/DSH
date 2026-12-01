package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCandidate
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor

/** Adapts the existing flat wire elements; missing description/value/window metadata stays unknown. */
internal object BackgroundRuntime {
    data class Fact(val element: Element, val clickable: Boolean, val longClickable: Boolean, val focused: Boolean)

    /** Only an already-required fresh baseline can add this refusal; no callback means no new read. */
    fun <T> beforeDispatch(wait: RuntimeWait?, read: () -> T?, frame: (T) -> RuntimeFrame,
                           publish: (T) -> ScreenSnapshot): ActionResult? {
        val accept = wait?.onBeforeDispatch ?: return null
        val captured = read()
        val fresh = captured?.let(frame)
        accept(fresh)
        if (fresh == null || !wait.shouldStopForSensitive(fresh.snapshot.secure) { fresh.hasSecretFields }) return null
        // The same capture gets a real public id through the driver's existing publication gate.
        return ActionResult(false, "当前页面含密码、验证码或受保护内容，没有继续操作；请交回用户。", // l10n:keep
            publish(checkNotNull(captured)))
    }

    fun frame(snapshot: ScreenSnapshot, facts: List<Fact>, complete: Boolean, hidden: Int,
              portrait: Boolean?, keyboardUp: Boolean?): RuntimeFrame {
        val lists = mutableListOf<Element>()
        val elements = facts.map { fact ->
            val e = fact.element
            while (lists.lastOrNull()?.let { it.indent >= e.indent } == true) lists.removeAt(lists.lastIndex)
            val parent = lists.lastOrNull()?.id
            if (e.isScrollable) lists += e
            val fields = listOf(e.role, e.label, e.viewId.orEmpty(), e.bounds.toString(), e.region.name,
                e.indent.toString(), e.states.joinToString("\u0001"), e.isPassword.toString(),
                e.isSecretField.toString(), e.isEditable.toString(), e.isScrollable.toString(),
                fact.clickable.toString(), fact.longClickable.toString(), fact.focused.toString())
            val key = fields.joinToString("|") { "${it.length}:$it" }
            ScreenElement(e.id, 0, e.packageName, e.id - 1,
                when { e.isEditable -> ElementKind.INPUT; e.isScrollable -> ElementKind.LIST; else -> ElementKind.ITEM },
                e.role, e.label, e.label, e.bounds?.let { Box(it.left, it.top, it.right, it.bottom) } ?: Box(0, 0, 0, 0),
                fact.clickable, fact.longClickable, e.isEditable, e.isPassword, e.isSecretField,
                checkable = false, scroll = 0, horizontal = false, viewId = e.viewId, sensitiveWord = null,
                listId = parent, parentId = null, fingerprint = key, key = key,
                description = null, value = null, focused = e.isEditable && fact.focused)
        }
        // The wire selects one application window. Zero groups that window locally; it is not a native window id.
        val formatted = FormattedScreen(snapshot.text, elements, elements.count { it.label.isNotEmpty() },
            snapshot.poorTree, elements.map { it.key }.toSet(), hidden)
        val keys = listOf(snapshot.packageName.orEmpty(), portrait.toString(), keyboardUp.toString()) + elements.map { it.key }
        return RuntimeFrame(snapshot, formatted, keys,
            complete && hidden == 0 && !snapshot.secure && snapshot.packageName != null,
            facts.any { it.element.isPassword || it.element.isSecretField })
    }

    data class Poll<T>(val value: T?, val waitMs: Long, val waitedFor: WaitedFor,
                       val candidates: List<PlanCandidate> = emptyList())

    /** No event source exists on this wire. Check the postread first, then sample at most every 250 ms. */
    fun <T> poll(initial: T?, timeoutMs: Long, remainingMs: () -> Long, nowMs: () -> Long,
                 sleep: (Long) -> Unit, cancelled: () -> Boolean, read: () -> T,
                 condition: (T) -> ConditionCheck): Poll<T> {
        val started = nowMs()
        fun elapsed() = (nowMs() - started).coerceAtLeast(0)
        fun active() { if (cancelled() || remainingMs() <= 0) throw InterruptedException() }
        var value = initial
        var initialCheck = true
        while (true) {
            active()
            if (value != null && (initialCheck || elapsed() <= timeoutMs)) when (val result = condition(value)) {
                ConditionCheck.Met -> return Poll(value, elapsed(), WaitedFor.EXPECT)
                is ConditionCheck.Ambiguous -> return Poll(value, elapsed(), WaitedFor.EXPECT, result.candidates)
                ConditionCheck.Pending -> Unit
            }
            initialCheck = false
            val left = minOf((timeoutMs - elapsed()).coerceAtLeast(0), remainingMs())
            if (left <= 0) return Poll(value, elapsed(), WaitedFor.TIMEOUT)
            if (value != null) sleep(minOf(250L, left))
            active()
            if (elapsed() >= timeoutMs) return Poll(value, elapsed(), WaitedFor.TIMEOUT)
            value = read()
        }
    }
}
