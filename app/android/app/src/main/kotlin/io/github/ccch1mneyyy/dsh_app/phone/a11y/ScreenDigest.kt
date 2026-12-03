package io.github.ccch1mneyyy.dsh_app.phone.a11y

/**
 * The screen an action hands back: what the previous one already showed is not repeated.
 *
 * Element ids are handed out in reading order, so when the new screen has the same elements in
 * the same order their ids are the previous screen's ids. Then unchanged lines can be left out —
 * the model still holds the previous screen (or an earlier result in the same turn). When the
 * count grows, unique keys may prove that every old element still has its old id and new ids
 * only follow them. Deletions, moved ids, ambiguous matches or a longer digest send the full
 * screen, keeping the existing "ids unchanged" protocol meaningful to every consumer.
 * The caller must know the previous screen reached the consumer; private plan captures need
 * a full result even when the element alignment itself is valid.
 */
internal object ScreenDigest {
    // l10n:keep agent screen format
    private const val NOTE = "提示："
    // l10n:keep agent screen format
    private val ZONES = setOf("顶部", "中部", "底部")
    // l10n:keep agent screen format matcher
    private val ELEMENT_LINE = Regex("""^\s*(?:列表\s+|[+⚠]*)\[(\d+)\]""")
    private val ELEMENT_ID = Regex("""(?:^|\s)[+⚠]*\[(\d+)\]""")

    fun text(previousId: String?, previous: FormattedScreen?, currentId: String, current: FormattedScreen, canReuse: Boolean = true, observationChanged: Boolean = false): String {
        val full = current.text
        if (previous == null || previousId == null || !canReuse || previous.elements.isEmpty() || current.elements.isEmpty()) return full
        // OCR can also contain unnumbered, read-only lines. Its ids and text are replaced together.
        if (previous.elements.any { it.coordinate != null } || current.elements.any { it.coordinate != null }) return full
        if (previous.elements.size != current.elements.size) return appended(previousId, previous, current) ?: full
        if (previous.elements.map { it.packageName to it.windowId } != current.elements.map { it.packageName to it.windowId }) return full
        // Changed ancestry needs the current parent/list context, even when node keys stay equal.
        if (current.elements.indices.any { index ->
            previous.elements[index].parentId != current.elements[index].parentId ||
                previous.elements[index].listId != current.elements[index].listId
        }) return full
        val before = previous.elements.map { it.observationKey }
        val now = current.elements.map { it.observationKey }
        val changed = now.indices.filter {
            before[it] != now[it] || previous.elements[it].sensitiveWord != current.elements[it].sensitiveWord
        }
        // The text budget may have hidden the only changed element.
        if (changed.isEmpty() && observationChanged) return full
        // l10n:keep agent screen format
        if (changed.isEmpty()) return "${headAndNotes(current)}\n（与 $previousId 相同，编号不变）"
        if (changed.size * 3 > now.size) return full
        val keep = keepWithAncestors(current, changed.map { it + 1 })
        val out = changedLines(current, keep)
        // l10n:keep agent screen format
        out.append("（变化摘要：其余 ${now.size - changed.size} 项与 $previousId 相同，编号不变）")
        return out.toString().takeIf { it.length < full.length } ?: full
    }

    private fun appended(previousId: String, previous: FormattedScreen, current: FormattedScreen): String? {
        // A budget omission is not an element removal. Only align one element-window context,
        // without secret fields; canReuse already guards full capture/window/IME changes.
        if (current.elements.size <= previous.elements.size || previous.hidden != 0 || current.hidden != 0) return null
        val context = previous.elements.first().let { it.packageName to it.windowId }
        if ((previous.elements + current.elements).any { (it.packageName to it.windowId) != context || it.password || it.secret }) return null
        val oldByKey = previous.elements.associateBy { it.key }
        val newByKey = current.elements.associateBy { it.key }
        if (oldByKey.size != previous.elements.size || newByKey.size != current.elements.size) return null
        // The text consumer retains old ids only for the existing "ids unchanged" suffix.
        // Matching by label alone must never rename or remove one of those retained targets.
        if (previous.elements.any { old -> newByKey[old.key]?.id != old.id }) return null

        val changed = current.elements.filter { now ->
            val old = oldByKey[now.key]
            old == null || old.observationKey != now.observationKey || old.listId != now.listId ||
                old.parentId != now.parentId || old.sensitiveWord != now.sensitiveWord
        }
        if (changed.size * 3 > current.elements.size) return null

        val keep = keepWithAncestors(current, changed.map { it.id })
        val out = changedLines(current, keep)
        // l10n:keep agent screen format
        out.append("（变化摘要：其余 ${current.elements.size - changed.size} 项与 $previousId 相同，编号不变）")
        return out.toString().takeIf { it.length < current.text.length }
    }

    private fun keepWithAncestors(current: FormattedScreen, ids: List<Int>): Set<Int> {
        val keep = mutableSetOf<Int>()
        fun include(id: Int?) {
            if (id == null || !keep.add(id)) return
            val element = current.element(id)!!
            include(element.listId)
            include(element.parentId)
        }
        ids.forEach { include(it) }
        return keep
    }

    private fun changedLines(current: FormattedScreen, keep: Set<Int>): StringBuilder {
        val out = StringBuilder()
        var zone: String? = null
        for ((index, line) in current.text.split('\n').withIndex()) {
            // l10n:keep a middle list is its own header, even when its row is unchanged
            if (line.startsWith("列表 [")) zone = null
            val id = ELEMENT_LINE.find(line)?.groupValues?.get(1)?.toIntOrNull()
            when {
                index == 0 || line.startsWith(NOTE) -> out.append(line).append('\n')
                id != null -> if (ELEMENT_ID.findAll(line).any { it.groupValues[1].toIntOrNull() in keep }) {
                    zone?.let { out.append(it).append('\n') }
                    zone = null
                    out.append(line).append('\n')
                }
                // l10n:keep agent screen format
                line.trim() in ZONES -> zone = line
            }
        }
        return out
    }

    /** Header line(s) and notes only: no element lines, no zone headings. */
    private fun headAndNotes(screen: FormattedScreen): String =
        screen.text.split('\n').filterIndexed { index, line -> index == 0 || line.startsWith(NOTE) }.joinToString("\n")
}
