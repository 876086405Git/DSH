package io.github.ccch1mneyyy.dsh_app.files.saf

object SafPermissionPolicy {
    const val DIRECTORY = 0x1ed // 0755
    const val FILE = 0x1a4 // 0644
    const val SSH_DIRECTORY = 0x1c0 // 0700
    const val SSH_FILE = 0x180 // 0600

    private val executableRoots = listOf(
        "/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/local/bin",
        "/lib", "/lib64", "/usr/lib", "/usr/lib64",
    )

    fun mode(
        guestPath: String,
        directory: Boolean,
        inherited: Int? = null,
        prefix: ByteArray = byteArrayOf(),
    ): Int {
        val ssh = guestPath.split('/').any { it == ".ssh" }
        var mode = inherited?.and(0xfff) ?: when {
            ssh && directory -> SSH_DIRECTORY
            ssh -> SSH_FILE
            directory -> DIRECTORY
            else -> FILE
        }
        if (!directory && executableRoots.any { guestPath.startsWith("$it/") }) {
            val name = guestPath.substringAfterLast('/')
            if (name.endsWith(".so") || ".so." in name || executable(prefix)) mode = mode or DIRECTORY
        }
        // An inherited mode never grants group/other access in a private SSH directory.
        return if (ssh) mode and 0xfc0 else mode
    }

    fun needsContent(guestPath: String): Boolean = executableRoots.any { guestPath.startsWith("$it/") } &&
        guestPath.substringAfterLast('/').let { !it.endsWith(".so") && ".so." !in it }

    fun appliesToChildren(guestPath: String): Boolean = guestPath.split('/').any { it == ".ssh" } ||
        executableRoots.any { guestPath == it || guestPath.startsWith("$it/") }

    fun executable(prefix: ByteArray): Boolean =
        (prefix.size >= 4 && prefix[0] == 0x7f.toByte() && prefix[1] == 0x45.toByte() &&
            prefix[2] == 0x4c.toByte() && prefix[3] == 0x46.toByte()) ||
            (prefix.size >= 2 && prefix[0] == '#'.code.toByte() && prefix[1] == '!'.code.toByte())
}
