package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds

/** Same-image action facts, including native elements outside the printed text prefix. */
internal data class BackgroundCoordinateTarget(val index: Int, val bounds: VisualBounds, val word: String) {
    // A gate-only action summary. Physical dispatch still uses the image receipt and its point.
    fun target(screenId: String, packageName: String) =
        TargetInfo(screenId, index, "", word, packageName, null, false, false, false)

    companion object {
        fun from(index: Int, bounds: VisualBounds, viewport: VisualBounds, text: String?, description: String?,
                 hint: String?, viewId: String?): BackgroundCoordinateTarget? {
            if (!bounds.overlaps(viewport)) return null
            val label = text?.takeIf { it.isNotBlank() } ?: description?.takeIf { it.isNotBlank() } ?: hint
            val word = SensitiveWords.confirmHit(label, viewId)
                ?: SensitiveWords.confirmHit(description, null)
                ?: SensitiveWords.confirmHit(hint, null) ?: return null
            return BackgroundCoordinateTarget(index, VisualBounds(maxOf(bounds.left, viewport.left),
                maxOf(bounds.top, viewport.top), minOf(bounds.right, viewport.right), minOf(bounds.bottom, viewport.bottom)), word)
        }

        /** The peer sends only the matched fixed word, never the original field contents. */
        fun parse(indices: Any?, bounds: Any?, words: Any?, width: Int, height: Int): List<BackgroundCoordinateTarget> {
            if (indices !is IntArray || bounds !is IntArray || words !is Array<*> ||
                indices.size > 600 || bounds.size != indices.size * 4 || words.size != indices.size) return emptyList()
            val viewport = VisualBounds(0, 0, width, height)
            val result = ArrayList<BackgroundCoordinateTarget>(indices.size)
            for (i in indices.indices) {
                val index = indices[i]
                val box = VisualBounds(bounds[i * 4], bounds[i * 4 + 1], bounds[i * 4 + 2], bounds[i * 4 + 3])
                val word = words[i] as? String ?: return emptyList()
                if (index !in 1..600 || (i > 0 && index <= indices[i - 1]) || !viewport.contains(box) ||
                    SensitiveWords.confirmHit(word, null) != word) return emptyList()
                result += BackgroundCoordinateTarget(index, box, word)
            }
            return result
        }
    }
}
