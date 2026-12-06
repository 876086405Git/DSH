package io.github.ccch1mneyyy.dsh_app.phone.background

/** Host decoding of the ordinary observation arrays; package identity belongs to the enclosing capture. */
internal object BackgroundElements {
    @Suppress("UNCHECKED_CAST")
    fun decode(value: (String) -> Any?, markNew: Boolean, previousLabels: Set<String>, hasNativeMetadata: Boolean): List<Element> {
        val n = value(Proto.COUNT) as? Int ?: 0
        val role = (value(Proto.A_ROLE) as? Array<String?>) ?: return emptyList()
        val label = (value(Proto.A_LABEL) as? Array<String?>) ?: return emptyList()
        val viewIds = (value(Proto.A_VIEW_ID) as? Array<String?>)
        val inputLabels = (value(Proto.A_INPUT_LABEL) as? Array<String?>)
        val states = (value(Proto.A_STATES) as? Array<String?>) ?: arrayOfNulls(n)
        val flags = (value(Proto.A_FLAGS) as? IntArray) ?: IntArray(n)
        val region = (value(Proto.A_REGION) as? IntArray) ?: IntArray(n)
        val indent = (value(Proto.A_INDENT) as? IntArray) ?: IntArray(n)
        val bounds = (value(Proto.A_BOUNDS) as? IntArray)?.takeIf { it.size == n * 4 }
        val native = BackgroundTargetMatch.native(n, value)
        if (hasNativeMetadata && native == null) return emptyList()
        val out = ArrayList<Element>(n)
        for (i in 0 until n) {
            val lbl = label[i].orEmpty()
            val f = flags.getOrElse(i) { 0 }
            out.add(
                Element(
                    id = i + 1,
                    role = role[i].orEmpty(),
                    label = lbl,
                    region = regionOf(region.getOrElse(i) { 1 }),
                    indent = indent.getOrElse(i) { 0 },
                    states = states[i]?.split('\u0001')?.filter { it.isNotEmpty() } ?: emptyList(),
                    sensitive = f and Proto.FLAG_SENSITIVE != 0,
                    isNew = markNew && lbl.isNotEmpty() && lbl !in previousLabels,
                    isPassword = f and Proto.FLAG_PASSWORD != 0,
                    isSecretField = f and Proto.FLAG_SECRET != 0,
                    isEditable = f and Proto.FLAG_EDITABLE != 0,
                    viewId = viewIds?.getOrNull(i),
                    isScrollable = f and Proto.FLAG_SCROLLABLE != 0,
                    bounds = bounds?.let { ElementBounds(it[i * 4], it[i * 4 + 1], it[i * 4 + 2], it[i * 4 + 3]) },
                    inputLabel = inputLabels?.getOrNull(i),
                    isSearchField = f and Proto.FLAG_SEARCH_FIELD != 0,
                    nativeWindowId = native?.get(i)?.windowId,
                    nativeBounds = native?.get(i)?.bounds,
                    nativeChecked = native?.get(i)?.checked,
                    nativeLabelHash = native?.get(i)?.labelHash,
                    nativeClassName = native?.get(i)?.className,
                    nativeIdentityCount = native?.get(i)?.identityCount,
                    nativeCaptureComplete = native?.get(i)?.complete == true,
                ),
            )
        }
        return out
    }

    private fun regionOf(code: Int): Region = when (code) {
        0 -> Region.TOP
        2 -> Region.BOTTOM
        else -> Region.MIDDLE
    }

}
