package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.CollectRejection
import io.github.ccch1mneyyy.dsh_app.phone.CollectResult
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait

/** The background collect loop, including its first read's native target receipt. */
internal object BackgroundCollect {
    data class Page(val snapshot: ScreenSnapshot, val elements: List<Element>, val value: (String) -> Any?)

    class ReadStopped(val reason: String, val rejection: CollectRejection? = null, val deadline: Boolean = false) : RuntimeException(reason)

    /** Following-page scrolls use their new screen; the caller retains the original allowed closure. */
    fun followingWait(wait: RuntimeWait): RuntimeWait = wait.copy(nativeReference = null, dispatchSelector = null,
        allowPrivateTargets = true,
        onBeforeDispatch = null, onDispatchObservation = null, onExistingDispatchCapture = null,
        onDispatchTarget = null, dispatchTargetAuthorization = null, onDispatchTargetObserved = null,
        onNativeTargetMissing = null)

    private fun container(elements: List<Element>, id: Int): Element? {
        val lists = mutableListOf<Element>()
        for (element in elements) {
            while (lists.lastOrNull()?.let { it.indent >= element.indent } == true) lists.removeAt(lists.lastIndex)
            if (element.isScrollable) lists += element
            if (element.id == id) return lists.lastOrNull()
        }
        return null
    }

    fun collect(target: PhoneAppIdentity, original: List<Element>, listId: Int, maxPages: Int, until: String?,
                allowed: () -> Boolean, canRead: (String?) -> Boolean,
                observe: (Map<String, Any?>?) -> Page, scroll: (ScreenSnapshot) -> ActionResult,
                beforeFirst: (Page) -> ActionResult? = { null },
                targetObserved: (Page, Element) -> Unit = { _, _ -> },
                nativeTargetMissing: () -> Unit = {}): CollectResult {
        if (!allowed()) return CollectResult(emptyList(), 0, PhoneTasks.STOPPED_MESSAGE, null)
        if (!canRead(target.packageName)) return CollectResult(emptyList(), 0,
            "本页内容不允许读取", null, rejection = CollectRejection.READ_REFUSED) // l10n:keep agent collect result
        val selected = container(original, listId)
        val request = selected?.let { BackgroundObserveTarget.request(target, it, original) }
        val limit = maxPages.coerceIn(1, 30)
        val seen = LinkedHashSet<String>()
        val readPackages = LinkedHashSet<String>()
        var pages = 0
        var stop = "listEnd"
        var last: ScreenSnapshot? = null
        var deadlineReached = false
        while (pages < limit) {
            if (!allowed()) { stop = PhoneTasks.STOPPED_MESSAGE; break }
            // Even an unusable old descriptor reads once, then refuses with this new screen.
            val page = try { observe(request.takeIf { pages == 0 }) } catch (stop: ReadStopped) {
                return CollectResult(seen.toList(), pages, stop.reason, last, readPackages, stop.rejection, stop.deadline)
            }
            val snapshot = page.snapshot
            last = snapshot
            val sources = snapshot.readPackages + listOfNotNull(snapshot.packageName)
            fun refused(message: String, rejection: CollectRejection = CollectRejection.INVALID_TARGET,
                        deadline: Boolean = false) = CollectResult(seen.toList(), pages, message, snapshot,
                readPackages + sources, rejection.takeUnless { deadline }, deadline)
            if (pages == 0) beforeFirst(page)?.let {
                return refused(it.message, CollectRejection.READ_REFUSED, it.deadlineReached)
            }
            if (snapshot.hidden || !canRead(snapshot.packageName) || sources.any { !canRead(it) })
                return refused("本页内容不允许读取", CollectRejection.READ_REFUSED) // l10n:keep agent collect result
            readPackages += sources
            var matched: Element? = null
            if (pages == 0) {
                if (!BackgroundObserveTarget.sourceMatches(target, page.value) || snapshot.packageName != target.packageName) {
                    val shown = TargetIdentity.shown(page.value(Proto.PKG), page.value(Proto.TARGET_UID))
                    return refused(Reasons.of(if (shown != null && shown != target) "foregroundChanged"
                        else "targetIdentityUnavailable"))
                }
                if (request == null) return refused(
                    "原观察缺少可核对的列表目标，没有收集；请按新屏幕重新选择。") // l10n:keep agent collect result
                val decoded = BackgroundObserveTarget.decode(page.value) ?: return refused(
                    "本次没有取得目标匹配结果，没有收集；请按新屏幕重新选择。") // l10n:keep agent collect result
                matched = (decoded as? BackgroundObserveTarget.Result.Found)?.let { found ->
                    page.elements.getOrNull(found.index - 1)?.takeIf { it.id == found.index && it.isScrollable }
                }
                val result = if (decoded is BackgroundObserveTarget.Result.Found && matched == null)
                    BackgroundObserveTarget.Result.Omitted(decoded.index) else decoded
                if (!allowed()) return refused(PhoneTasks.STOPPED_MESSAGE)
                if (result == BackgroundObserveTarget.Result.Missing) nativeTargetMissing()
                if (result !is BackgroundObserveTarget.Result.Found)
                    return refused(BackgroundObserveTarget.refusal(result, checkNotNull(selected).label),
                        if (result is BackgroundObserveTarget.Result.Ambiguous) CollectRejection.TARGET_AMBIGUOUS
                        else CollectRejection.TARGET_NOT_FOUND)
                targetObserved(page, checkNotNull(matched))
            }
            if (!allowed()) { stop = PhoneTasks.STOPPED_MESSAGE; break }
            val before = seen.size
            val elements = if (limit == 1) {
                val list = checkNotNull(matched)
                page.elements.drop(list.id).takeWhile { it.indent > list.indent }
            } else page.elements // Preserve the existing multi-page, whole-page collection.
            val stopTextMatched = addBackgroundCollectPage(seen, elements, until)
            pages++
            if (stopTextMatched) { stop = "untilMatched"; break }
            if (limit > 1 && seen.size == before) { stop = "listEnd"; break }
            if (pages >= limit) {
                val openList = matched != null && matched.id + elements.size == page.elements.size
                stop = if (limit == 1 && (page.value(Proto.TREE_COMPLETE) != true || openList &&
                        (page.value(Proto.ELEMENT_OVERFLOW) != 0 || page.value(Proto.COUNT) != page.elements.size))) {
                    "页面只读了一部分，无法确认列表是否到底" // l10n:keep agent collect result
                } else "pageLimit"
                break
            }
            val action = scroll(snapshot)
            if (!action.ok) { stop = action.message; deadlineReached = action.deadlineReached; break }
        }
        return CollectResult(seen.toList(), pages, stop, last, readPackages, deadlineReached = deadlineReached)
    }
}

/** Earlier pages already failed the same stop text. Keep the entire page, including rows after a match. */
internal fun addBackgroundCollectPage(seen: MutableSet<String>, elements: List<Element>, until: String?): Boolean {
    var matched = false
    for (element in elements) {
        val label = element.label
        if (label.isEmpty() || !seen.add(label)) continue
        if (until != null && !matched && label.contains(until)) matched = true
    }
    return matched
}
