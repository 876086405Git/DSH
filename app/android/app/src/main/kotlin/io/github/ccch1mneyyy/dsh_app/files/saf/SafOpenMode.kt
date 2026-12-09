package io.github.ccch1mneyyy.dsh_app.files.saf

enum class SafOpenMode(val wire: String, val writable: Boolean, val preserve: Boolean, val append: Boolean = false) {
    READ("r", false, true),
    WRITE("w", true, false),
    TRUNCATE("wt", true, false),
    APPEND("wa", true, true, true),
    READ_WRITE("rw", true, true),
    READ_WRITE_TRUNCATE("rwt", true, false);

    companion object {
        fun parse(value: String): SafOpenMode = entries.firstOrNull { it.wire == value }
            ?: throw IllegalArgumentException("Unsupported document mode: $value")
    }
}
