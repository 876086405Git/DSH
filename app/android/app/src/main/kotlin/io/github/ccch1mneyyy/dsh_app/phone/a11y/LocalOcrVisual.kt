package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds

/** Same-capture OCR only. Numbered regions still require the original coordinate admission. */
internal object LocalOcrVisual {
    data class Region(val text: String, val risk: Boolean, val legacy: String,
        val point: Pair<Int, Int>?, val bounds: Box?)

    /** Visible native control from this capture, already classified as an ordinary visual target. */
    data class NativeTarget(val windowId: Int, val packageName: String?, val label: String,
        val fullText: String, val bounds: Box)

    data class Output(val text: String, val sensitiveText: Boolean, val hasPoints: Boolean,
        val elements: List<ScreenElement> = emptyList(), private val regions: List<Region> = emptyList(),
        private val truncated: Boolean = false, private val readOnlyTexts: List<String> = emptyList()) {

        /** Call only after this capture has a coordinate candidate; it does not accept that candidate. */
        fun numbered(firstId: Int, windowId: Int, packageName: String?,
                     nativeTargets: List<NativeTarget> = emptyList()): Output {
            if (!hasPoints) return this
            // l10n:keep model OCR format
            val out = StringBuilder("本机文字区域（方括号编号可用于 tap，仍走原坐标确认；V 行只读，文字不证明页面完整或目标可点击）：\n")
            val numbered = mutableListOf<ScreenElement>()
            val readOnly = mutableListOf<String>()
            var bytes = out.toString().toByteArray(Charsets.UTF_8).size
            val reserve = TRUNCATED.toByteArray(Charsets.UTF_8).size
            var clipped = truncated
            for (region in regions) {
                // A short, complete ordinary label in the same control is already addressable
                // natively. Never merge by a clipped prefix, text alone, or partial overlap.
                val box = region.bounds
                if (!region.risk && region.point != null && box != null && packageName != null &&
                    region.text.length in 1 until ScreenFormat.LABEL_CAP &&
                    nativeTargets.count { native ->
                        native.windowId == windowId && native.packageName == packageName &&
                            native.label == region.text && native.fullText == region.text &&
                            !native.bounds.isEmpty && native.bounds.left <= box.left && native.bounds.top <= box.top &&
                            native.bounds.right >= box.right && native.bounds.bottom >= box.bottom
                    } == 1) continue
                val id = firstId + numbered.size
                val label = ScreenFormat.clip(region.text, ScreenFormat.LABEL_CAP)
                // l10n:keep model OCR format; keep recognized text quoted data
                val line = if (region.point == null) region.legacy else
                    "[$id] 文字区域 ${Json.write(label)}" + (if (region.risk) " ⚠" else "") + "\n"
                val size = line.toByteArray(Charsets.UTF_8).size
                if (bytes + size + reserve > MAX_BYTES) { clipped = true; break }
                out.append(line)
                bytes += size
                if (region.point == null) { readOnly += region.text; continue }
                val fingerprint = "ocr|w$windowId|${region.bounds}|${region.text}"
                numbered += ScreenElement(id = id, windowId = windowId, packageName = packageName,
                    ref = -1, kind = ElementKind.ITEM, role = "文字区域", label = label, // l10n:keep native role
                    fullText = ScreenFormat.clip(region.text, ScreenFormat.FULL_CAP), bounds = checkNotNull(region.bounds),
                    clickable = false, longClickable = false, editable = false, password = false, secret = false,
                    checkable = false, scroll = 0, horizontal = false, viewId = null,
                    sensitiveWord = SafetyRules.sensitiveWord(region.text), listId = null, parentId = null,
                    fingerprint = fingerprint, key = "ocr|$label", coordinate = region.point, ocrText = region.text)
            }
            if (clipped) out.append(TRUNCATED)
            return copy(text = out.toString(), hasPoints = numbered.isNotEmpty(), elements = numbered.toList(),
                truncated = clipped, readOnlyTexts = readOnly.toList())
        }

        fun appendTo(screen: FormattedScreen, renderedText: String = screen.text + "\n" + text): FormattedScreen =
            if (elements.isEmpty() && readOnlyTexts.isEmpty()) screen else FormattedScreen(renderedText, screen.elements + elements,
                screen.textNodes, screen.poorTree, screen.keys + elements.map { it.key }, screen.hidden,
                screen.readOnlyOcrTexts + readOnlyTexts)
    }

    private const val MAX_BYTES = 16 * 1024
    private const val MAX_LINES = 256
    // l10n:keep model OCR diagnostics
    private const val TRUNCATED = "\n文字识别列表已截断，结果不完整；不能据此证明页面安全。"

    /** The caller establishes ownership, bounded capture dimensions and the raw bitmap's linear
     * correspondence to viewport. MAIN scales to 1300; BG retains its bounded capture dimensions. */
    fun format(result: LocalOcrResult, rawWidth: Int, rawHeight: Int,
        viewport: VisualBounds, geometry: ImageGeometry): Output {
        if (result !is LocalOcrResult.Recognized) return Output(LocalOcrBoundary.message(result), false, false)
        val sensitive = result.lines.any { SafetyRules.isSecret(it.text) || ScreenMask.mask(it.text) != it.text }
        var hasPoints = false
        val regions = mutableListOf<Region>()
        var truncated = false
        // l10n:keep model OCR format
        val out = StringBuilder("本机文字区域（截图像素 ${geometry.width}×${geometry.height}）：V 编号不是 tap 的原生 id；坐标仅供 tap_xy，仍须原有确认。文字不证明完整、安全或可点击。\n")
        var bytes = out.toString().toByteArray(Charsets.UTF_8).size
        val reserve = TRUNCATED.toByteArray(Charsets.UTF_8).size
        val validGeometry = rawWidth > 0 && rawHeight > 0 && viewport.valid &&
            viewport.right.toLong() - viewport.left <= Int.MAX_VALUE &&
            viewport.bottom.toLong() - viewport.top <= Int.MAX_VALUE &&
            geometry.width > 0 && geometry.height > 0 &&
            geometry.originX == viewport.left && geometry.originY == viewport.top &&
            geometry.scaleX.isFinite() && geometry.scaleY.isFinite() &&
            geometry.scaleX > 0f && geometry.scaleY > 0f &&
            geometry.scaleX == geometry.width.toFloat() / (viewport.right - viewport.left) &&
            geometry.scaleY == geometry.height.toFloat() / (viewport.bottom - viewport.top)
        for ((index, line) in result.lines.withIndex()) {
            if (index == MAX_LINES) { out.append(TRUNCATED); truncated = true; break }
            // Secret labels mask the entire record before quoting. Bare unlabelled secrets cannot
            // be recognized by this matcher; SDK admission and existing known-secret gates remain.
            val secret = SafetyRules.isSecret(line.text)
            val text = if (secret) SafetyRules.MASK else ScreenMask.mask(line.text)
            val risk = secret || SafetyRules.sensitiveWord(line.text) != null
            val validBox = rawWidth > 0 && rawHeight > 0 && line.left >= 0 && line.top >= 0 &&
                line.right > line.left && line.bottom > line.top && line.right <= rawWidth && line.bottom <= rawHeight
            val box = if (validBox && validGeometry) VisualBounds(
                floor(line.left, geometry.width, rawWidth), floor(line.top, geometry.height, rawHeight),
                ceil(line.right, geometry.width, rawWidth), ceil(line.bottom, geometry.height, rawHeight)) else null
            val x = if (box != null && !sensitive) hit(box.left, box.right, viewport.left,
                viewport.right - viewport.left, rawWidth, line.left, line.right) { geometry.toScreen(it, 0)!!.first } else null
            val y = if (box != null && !sensitive) hit(box.top, box.bottom, viewport.top,
                viewport.bottom - viewport.top, rawHeight, line.top, line.bottom) { geometry.toScreen(0, it)!!.second } else null
            // l10n:keep model OCR format; quote after masking, never interpolate raw OCR
            val record = "V${index + 1} ${Json.write(text)}" +
                (if (risk) " [敏感线索，需逐步确认或交用户]" else "") +
                (if (box != null) " box=[${box.left},${box.top},${box.right},${box.bottom})" else "") +
                (if (x != null && y != null) " point=($x,$y)" else " [只读文字，未提供点击点]") + "\n"
            val size = record.toByteArray(Charsets.UTF_8).size
            if (bytes + size + reserve > MAX_BYTES) { out.append(TRUNCATED); truncated = true; break }
            out.append(record)
            val point = if (x != null && y != null) x to y else null
            val bounds = if (point != null) Box(
                viewport.left + floor(line.left, viewport.right - viewport.left, rawWidth),
                viewport.top + floor(line.top, viewport.bottom - viewport.top, rawHeight),
                viewport.left + ceil(line.right, viewport.right - viewport.left, rawWidth),
                viewport.top + ceil(line.bottom, viewport.bottom - viewport.top, rawHeight)) else null
            regions += Region(text, risk, record, point, bounds)
            if (point != null) hasPoints = true
            bytes += size
        }
        return Output(out.toString(), sensitive, hasPoints, regions = regions.toList(), truncated = truncated,
            readOnlyTexts = regions.map { it.text })
    }

    private fun floor(value: Int, shown: Int, raw: Int): Int = (value.toLong() * shown / raw).toInt()
    private fun ceil(value: Int, shown: Int, raw: Int): Int = ((value.toLong() * shown + raw - 1) / raw).toInt()

    /** Real Float division/addition/roundToInt are monotone for finite positive scale.
     * Lower-bound search includes plateaus and saturation; the upper edge is checked separately.
     * The domain is the outward screenshot box, not the entire screenshot. Float quantization
     * may leave a valid point outside this box; we deliberately do not expose that point. */
    private fun hit(start: Int, end: Int, origin: Int, viewport: Int,
        raw: Int, low: Int, high: Int, toDevice: (Int) -> Int): Int? {
        val lower = low.toLong() * viewport
        var lo = start
        var hi = end
        while (lo < hi) {
            val mid = ((lo.toLong() + hi) / 2).toInt()
            val actual = (toDevice(mid).toLong() - origin) * raw
            if (actual < lower) lo = mid + 1 else hi = mid
        }
        if (lo == end) return null
        val actual = (toDevice(lo).toLong() - origin) * raw
        return if (actual >= lower && actual < high.toLong() * viewport) lo else null
    }
}
