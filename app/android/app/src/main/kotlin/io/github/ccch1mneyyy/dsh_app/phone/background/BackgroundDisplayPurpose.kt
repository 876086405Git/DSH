package io.github.ccch1mneyyy.dsh_app.phone.background

/** Task content should survive unexpected display removal. Maintenance activities are disposable. */
internal enum class BackgroundDisplayPurpose {
    TASK, INPUT_PROBE, TARGET_SELF_CHECK;

    fun flags(resolve: (String) -> Int): Int {
        val common = listOf("PUBLIC", "OWN_CONTENT_ONLY", "SUPPORTS_TOUCH", "TRUSTED", "OWN_FOCUS",
            "STEAL_TOP_FOCUS_DISABLED").fold(0) { bits, name -> bits or resolve(name) }
        if (this == TASK) return common
        val maintenance = common or resolve("DESTROY_CONTENT_ON_REMOVAL")
        return if (this == INPUT_PROBE) maintenance or resolve("PRESENTATION") else maintenance
    }
}
