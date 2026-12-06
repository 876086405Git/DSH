package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources

/** Optional facts from an ordinary action's existing tree, never an admission gate or a new read. */
internal object BackgroundDispatchObservation {
    data class LabelSource(val label: String, val source: String?, val indent: Int, val scrollable: Boolean)

    /** Only the actual target and its list ancestors contribute; no second tree read is needed. */
    fun clippedSources(elements: List<LabelSource>, targetId: Int): List<PhoneSkillClippedSources.Fact> {
        val target = elements.getOrNull(targetId - 1) ?: return emptyList()
        val ancestors = mutableListOf<Int>()
        for (index in 0 until targetId - 1) {
            val element = elements[index]
            while (ancestors.lastOrNull()?.let { elements[it].indent >= element.indent } == true)
                ancestors.removeAt(ancestors.lastIndex)
            if (element.scrollable) ancestors += index
        }
        while (ancestors.lastOrNull()?.let { elements[it].indent >= target.indent } == true)
            ancestors.removeAt(ancestors.lastIndex)
        val budget = PhoneSkillClippedSources.Budget()
        return buildList {
            for (index in ancestors + (targetId - 1)) {
                val element = elements[index]
                val source = element.source ?: continue
                val masked = BackgroundTree.redact(source.replace('\n', ' ').replace('\r', ' ').trim())
                val fact = PhoneSkillClippedSources.capture(element.label, masked, ScreenFormat.LABEL_CAP, budget)
                    ?: continue
                if (fact.limited) { clear(); add(fact); break }
                add(fact)
            }
        }
    }

    fun clippedSources(raw: Any?): List<PhoneSkillClippedSources.Fact> =
        (raw as? ByteArray)?.let(PhoneSkillClippedSources::decode).orEmpty()

    fun requested(op: String?, enabled: Any?, hasElement: Boolean, submit: Boolean): Boolean =
        enabled == true && when (op) {
            Proto.OP_TAP -> true
            Proto.OP_SCROLL -> hasElement
            Proto.OP_TEXT -> !submit
            else -> false
        }

    fun valid(expected: PhoneAppIdentity, value: (String) -> Any?): Boolean {
        if (value(Proto.DISPATCH_OBSERVATION_VERSION) != 1 ||
            !TargetIdentity.receipt(expected, value(Proto.TARGET_IDENTITY_VERSION), value(Proto.PKG), value(Proto.TARGET_UID)) ||
            value(Proto.POOR) !is Boolean || value(Proto.DISPATCH_HAS_SECRETS) !is Boolean) return false
        return readableTree(expected.packageName, value)
    }

    /** The same bounded, typed native rows and their read sources also accompany target refusals. */
    fun readableTree(expectedPackage: String, value: (String) -> Any?): Boolean {
        if (value(Proto.TREE_COMPLETE) !is Boolean ||
            value(Proto.SECURE)?.let { it != false } == true ||
            value(Proto.FRAME_NOT_READY)?.let { it != false } == true ||
            value(Proto.PORTRAIT)?.let { it !is Boolean } == true ||
            value(Proto.KEYBOARD_UP)?.let { it !is Boolean } == true) return false
        val overflow = value(Proto.ELEMENT_OVERFLOW) as? Int ?: return false
        if (overflow !in 0..600) return false
        val count = (value(Proto.COUNT) as? Int)?.takeIf { it in 0..600 } ?: return false
        if (count + overflow > 600) return false
        if (readPackages(expectedPackage, value(Proto.DISPATCH_READ_PACKAGES)) == null) return false
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES, Proto.A_VIEW_ID, Proto.A_INPUT_LABEL)) {
            val array = value(key) as? Array<*> ?: return false
            val required = key == Proto.A_ROLE || key == Proto.A_LABEL || key == Proto.A_STATES
            if (array.size != count || array.any { it !is String && (it != null || required) }) return false
        }
        for (key in listOf(Proto.A_FLAGS, Proto.A_REGION, Proto.A_INDENT))
            if ((value(key) as? IntArray)?.size != count) return false
        if ((value(Proto.A_BOUNDS) as? IntArray)?.size != count * 4) return false
        return true
    }

    fun readPackages(expectedPackage: String, raw: Any?): Set<String>? {
        val sources = raw as? Array<*> ?: return null
        if (sources.isEmpty() || sources.size > 601 ||
            sources.any { it !is String || it.isBlank() || it.length > 255 } ||
            expectedPackage !in sources) return null
        return sources.map { it as String }.toSet()
    }

    /** No acknowledgement or malformed/missing facts means unknown. A serialized prefix
     * may prove a positive match, but cannot provide complete negative evidence. */
    fun <T> accept(wait: RuntimeWait?, expected: PhoneAppIdentity, acknowledged: Any?,
                   attachment: () -> T?, value: (T, String) -> Any?, frame: (T) -> RuntimeFrame) {
        val accept = wait?.onDispatchObservation ?: return
        val before = if (acknowledged != true) null else try {
            attachment()?.takeIf { captured -> valid(expected) { key -> value(captured, key) } }?.let { captured ->
                val observed = frame(captured)
                val sources = checkNotNull(readPackages(expected.packageName, value(captured, Proto.DISPATCH_READ_PACKAGES)))
                observed.copy(snapshot = observed.snapshot.copy(readPackages = sources),
                    complete = observed.complete && value(captured, Proto.TREE_COMPLETE) == true &&
                        value(captured, Proto.ELEMENT_OVERFLOW) == 0,
                    hasSecretFields = observed.hasSecretFields || value(captured, Proto.DISPATCH_HAS_SECRETS) == true)
            }
        } catch (error: InterruptedException) { throw error } catch (_: Exception) { null }
        accept(before)
    }

    /** Extra serialization runs after the original action. Its failure cannot rewrite that receipt. */
    fun <T> attach(encode: () -> T?, publish: (T) -> Unit) {
        try { encode()?.let(publish) }
        catch (error: InterruptedException) { Thread.currentThread().interrupt() }
        catch (_: Exception) { }
    }
}
