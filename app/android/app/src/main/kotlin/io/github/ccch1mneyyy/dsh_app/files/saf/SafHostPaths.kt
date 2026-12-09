package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File

internal enum class SafHostAccess { METADATA, READ, LIST, WRITE }
internal data class SafHostPath(val segments: List<String>, val pool: Boolean)

/** Host paths accepted by the native adapter, relative to the trusted app files directory. */
internal class SafHostPaths(rootfs: File) {
    val rootfs: File = rootfs.absoluteFile.toPath().normalize().toFile()
    val base: File = this.rootfs.parentFile.parentFile
    private val root = this.rootfs.toPath()
    private val tawc = File(this.rootfs.parentFile, "tawcroot").toPath()

    init {
        require(this.rootfs.name == "rootfs" && this.rootfs.parentFile.name == "runtime") { "Invalid runtime root" }
    }

    fun plan(file: File, access: SafHostAccess): SafHostPath {
        val path = file.absoluteFile.toPath()
        if (path != path.normalize()) throw SecurityException("Noncanonical host path")
        val relative: List<String>
        val pool: Boolean
        if (path.startsWith(root)) {
            relative = root.relativize(path).map { it.toString() }.filter { it.isNotEmpty() }
            if (relative.firstOrNull() in HIDDEN) throw SecurityException("Hidden guest directory")
            pool = relative.take(2) == listOf("root", ".l2s")
            if (pool) {
                val objectName = relative.size == 3 && relative[2].startsWith(".l2s.") && relative[2].length > 5
                val anchor = relative.size == 2
                if (!objectName && !(anchor && access == SafHostAccess.METADATA)) {
                    throw SecurityException("Cannot browse the link pool")
                }
            }
        } else if (path.startsWith(tawc)) {
            relative = tawc.relativize(path).map { it.toString() }.filter { it.isNotEmpty() }
            pool = true
            val objectName = relative.size == 2 && relative[0] == "link" && TOKEN.matches(relative[1])
            val anchor = relative.isEmpty() || relative == listOf("link")
            if (!objectName && !(anchor && access == SafHostAccess.METADATA)) {
                throw SecurityException("Cannot browse the link pool")
            }
        } else {
            throw SecurityException("Host path is outside the shared runtime")
        }
        if (pool && access != SafHostAccess.READ && access != SafHostAccess.METADATA) {
            throw SecurityException("Link objects are read only")
        }
        return SafHostPath(base.toPath().relativize(path).map { it.toString() }, pool)
    }

    fun requireMutableName(file: File) {
        plan(file, SafHostAccess.WRITE)
        if (file.absoluteFile == rootfs || file.absoluteFile == File(rootfs, "root") ||
            file.absoluteFile == File(rootfs, "root/workspace")) {
            throw SecurityException("Cannot change a shared root")
        }
    }

    companion object {
        private val HIDDEN = setOf("proc", "sys", "dev", "sdcard", "storage")
        private val TOKEN = Regex("[0-9]+(-[0-9]+)?")
    }
}
