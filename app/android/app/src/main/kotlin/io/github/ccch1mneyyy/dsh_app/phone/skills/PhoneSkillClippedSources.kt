package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale

/** Complete suffix commitments from an actual masked source, never a short input-prefix guess. */
object PhoneSkillClippedSources {
    internal const val MAX_WORK = 2_000_000
    internal class Budget { internal var remaining = MAX_WORK }
    internal data class DisplayDigest(val length: Int, val digest: String, val suffix: String?)
    /** Masked strings from this call's after frame, never retained in a prepared run. */
    class Source internal constructor(private val displayed: String, private val source: String, private val cap: Int) {
        private val displays = forms(displayed)
        internal fun matchesDisplay(foldedValues: List<String>): Boolean =
            foldedValues.any { value -> displays.any(value::contains) }
        internal fun capture(budget: Budget): Fact? = PhoneSkillClippedSources.capture(displayed, source, cap, budget)
    }
    class Fact internal constructor(
        internal val displays: List<DisplayDigest>, hashes: ByteArray,
        val work: Int, val limited: Boolean = false,
    ) {
        private val suffixes = hashes.copyOf()
        val retainedBytes: Int get() = 96 + displays.size * 162 + suffixes.size
        internal fun matches(values: Set<String>): Boolean = (suffixes.indices step 32).any { offset ->
            hex(suffixes, offset) in values
        }
        internal fun packed() = suffixes.copyOf()
    }
    private fun limited() = Fact(emptyList(), byteArrayOf(), MAX_WORK + 1, true)
    private fun hex(bytes: ByteArray, offset: Int = 0): String = buildString(64) {
        val alphabet = "0123456789abcdef"
        for (index in offset until offset + 32) {
            val byte = bytes[index].toInt() and 255
            append(alphabet[byte ushr 4]); append(alphabet[byte and 15])
        }
    }
    private fun digest(value: String): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        for (char in value) { digest.update((char.code ushr 8).toByte()); digest.update(char.code.toByte()) }
        return digest.digest()
    }
    // Keep simple-case pairs together before full string casing expands characters.
    internal fun fold(value: String) = buildString(value.length) {
        var index = 0
        while (index < value.length) {
            val point = value.codePointAt(index)
            appendCodePoint(Character.toLowerCase(Character.toUpperCase(point)))
            index += Character.charCount(point)
        }
    }.uppercase(Locale.ROOT)
    private fun forms(value: String) = listOf(value, Normalizer.normalize(value, Normalizer.Form.NFKC))
        .map(::fold).distinct()

    /** Null is unknown. A work overflow is learning evidence of LIMIT, never a dispatch failure. */
    internal fun capture(displayed: String, source: String, cap: Int, budget: Budget): Fact? {
        if (cap !in listOf(ScreenFormat.LABEL_CAP, ScreenFormat.FULL_CAP) || source.length <= cap ||
            ScreenFormat.clip(source, cap) != displayed) return null
        if (source.length > budget.remaining) { budget.remaining = -1; return limited() }
        val start = budget.remaining
        fun hash(value: String): ByteArray? {
            budget.remaining -= maxOf(1, value.length)
            return if (budget.remaining < 0) null else digest(value)
        }
        val displays = mutableListOf<DisplayDigest>()
        for (form in forms(displayed)) {
            val hashed = hash(form) ?: return limited()
            displays += DisplayDigest(form.length, hex(hashed),
                if (form.endsWith("…")) "…" else null)
        }
        val packed = ByteArrayOutputStream()
        for (offset in 0 until cap - 1) {
            if (offset > 0 && source[offset].isLowSurrogate() && source[offset - 1].isHighSurrogate()) continue
            for (form in forms(source.substring(offset))) packed.write(hash(form) ?: return limited())
        }
        return Fact(displays.toList(), packed.toByteArray(), start - budget.remaining)
    }

    /** The caller supplies its existing dispatch frame; this never reads or advances the screen. */
    internal fun observe(selector: PlanSelector.Literal, target: ScreenElement, frame: RuntimeFrame?): List<Fact> {
        if (frame == null || !frame.complete || frame.snapshot.secure || frame.snapshot.hidden || frame.hasSecretFields) return emptyList()
        val found = PhoneSelector.resolve(selector, frame.formatted) as? SelectorResolution.Found ?: return emptyList()
        if (found.element.observationKey != target.observationKey || found.element.coordinate != null) return emptyList()
        val budget = Budget()
        return buildList {
            var current: PlanSelector.Literal? = selector
            while (current != null) {
                val element = (PhoneSelector.resolve(current, frame.formatted) as? SelectorResolution.Found)?.element ?: break
                if (!element.secret && !element.password && element.coordinate == null) {
                    addAll(element.clippedSources)
                    addAll(captureElement(element, budget))
                }
                current = current.within as? PlanSelector.Literal
            }
        }
    }

    /** An actual input name can be retained even when its action selector contains only an id. */
    internal fun observeInputLabel(selector: PlanSelector.Literal, target: ScreenElement,
                                  frame: RuntimeFrame?, inputLabel: String?): List<Fact> {
        if (inputLabel == null || target.unclippedLabel == null) return emptyList()
        if (frame == null || !frame.complete || frame.snapshot.secure || frame.snapshot.hidden || frame.hasSecretFields) return emptyList()
        val element = (PhoneSelector.resolve(selector, frame.formatted) as? SelectorResolution.Found)?.element
            ?: return emptyList()
        if (element.observationKey != target.observationKey || element.coordinate != null ||
            element.secret || element.password || element.label != inputLabel) return emptyList()
        return captureElement(element, Budget(), description = false)
    }

    /** Only actual after candidates and their scopes, using masked sources in that same frame.
     * Hashing waits for projection of a matching literal; an unused candidate consumes no work.
     * Dispatch attachments are deliberately not reused as evidence for a later observation. */
    internal fun observePostconditions(conditions: List<PlanCondition>, frame: RuntimeFrame?): List<Source> {
        if (frame == null || !frame.complete || frame.snapshot.secure || frame.snapshot.hidden || frame.hasSecretFields) return emptyList()
        val seenLabels = mutableSetOf<ScreenElement>()
        val seenDescriptions = mutableSetOf<ScreenElement>()
        val sources = mutableListOf<Source>()
        fun add(displayed: String, source: String?, cap: Int) {
            if (source != null && source.length > cap && ScreenFormat.clip(source, cap) == displayed)
                sources += Source(displayed, source, cap)
        }
        for (condition in conditions) {
            var current = when (condition) {
                is PlanCondition.Exists -> condition.selector
                is PlanCondition.TextEquals -> condition.selector
                else -> null
            } as? PlanSelector.Literal ?: continue
            if (!PhoneSkillSelectorProjection.mayBeClipped(current)) continue
            while (true) {
                val element = (PhoneSelector.resolve(current, frame.formatted) as? SelectorResolution.Found)?.element ?: break
                if (!element.secret && !element.password && element.coordinate == null) {
                    val label = current.text != null && seenLabels.add(element)
                    val description = current.desc != null && seenDescriptions.add(element)
                    if (label) add(element.label, element.unclippedLabel, ScreenFormat.LABEL_CAP)
                    if (description) element.description?.let { add(it, element.unclippedDescription, ScreenFormat.FULL_CAP) }
                }
                current = current.within as? PlanSelector.Literal ?: break
            }
        }
        return sources
    }

    private fun captureElement(element: ScreenElement, budget: Budget,
        label: Boolean = true, description: Boolean = true): List<Fact> = buildList {
        if (label) element.unclippedLabel?.let { source ->
            capture(element.label, source, ScreenFormat.LABEL_CAP, budget)?.let(::add)
        }
        if (description) element.unclippedDescription?.let { source -> element.description?.let { displayed ->
            capture(displayed, source, ScreenFormat.FULL_CAP, budget)?.let(::add)
        } }
    }

    /** Optional bounded transport. Invalid or absent packets remain unknown to old consumers. */
    internal fun encode(facts: List<Fact>): ByteArray = runCatching {
        val retained = if (facts.sumOf { it.retainedBytes.toLong() } > PhoneTaskTrace.MAX_BYTES)
            listOf(limited()) else facts
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use { out ->
            out.writeInt(1); out.writeInt(retained.size)
            for (fact in retained) {
                out.writeInt(fact.work); out.writeBoolean(fact.limited); out.writeInt(fact.displays.size)
                for (display in fact.displays) {
                    out.writeInt(display.length); out.writeUTF(display.digest); out.writeUTF(display.suffix.orEmpty())
                }
                val packed = fact.packed(); out.writeInt(packed.size); out.write(packed)
            }
        }
        bytes.toByteArray()
    }.getOrDefault(byteArrayOf())

    internal fun decode(bytes: ByteArray): List<Fact>? = runCatching {
        require(bytes.size <= PhoneTaskTrace.MAX_BYTES)
        DataInputStream(ByteArrayInputStream(bytes)).use { input ->
            require(input.readInt() == 1)
            val count = input.readInt(); require(count in 0..60)
            val facts = List(count) {
                val work = input.readInt(); val limited = input.readBoolean()
                require(work in 0..MAX_WORK + 1)
                val size = input.readInt(); require(size in 0..2)
                val displays = List(size) {
                    val length = input.readInt(); val hash = input.readUTF(); val suffix = input.readUTF()
                    require(length in 1..MAX_WORK && hash.matches(Regex("[0-9a-f]{64}")))
                    require(suffix.isEmpty() || suffix == "…")
                    DisplayDigest(length, hash, suffix.takeIf(String::isNotEmpty))
                }
                val sizeBytes = input.readInt(); require(sizeBytes in 0..PhoneTaskTrace.MAX_BYTES && sizeBytes % 32 == 0)
                val packed = ByteArray(sizeBytes); input.readFully(packed)
                require(limited || work <= MAX_WORK && displays.isNotEmpty() && packed.isNotEmpty())
                Fact(displays, packed, work, limited)
            }
            require(input.available() == 0 && facts.sumOf { it.retainedBytes.toLong() } <= PhoneTaskTrace.MAX_BYTES)
            facts
        }
    }.getOrNull()
}
