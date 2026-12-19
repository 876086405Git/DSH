package io.github.ccch1mneyyy.dsh_app.root

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Writes/removes `/var/lib/dsh-app/root/bridge.json` (0600) inside the local rootfs.
 * Independent of [io.github.ccch1mneyyy.dsh_app.phone.PhoneGuest] and accessibility.
 */
object RootGuest {
    const val STATE_DIR = "/var/lib/dsh-app/root"
    const val CONFIG = "$STATE_DIR/bridge.json"

    data class Endpoint(val abstractName: String?, val tcpPort: Int?, val token: String)

    fun configJson(endpoint: Endpoint): String = Json.write(
        linkedMapOf(
            "v" to 1,
            "abstract" to endpoint.abstractName,
            "tcpPort" to endpoint.tcpPort,
            "token" to endpoint.token,
        ),
    ) + "\n"

    fun writeConfig(rootfs: File, endpoint: Endpoint) {
        val dir = realDir(guestFile(rootfs, STATE_DIR))
        writeAtomicOwnerOnly(File(dir, "bridge.json"), configJson(endpoint))
    }

    fun clearConfig(rootfs: File) {
        try {
            guestFile(rootfs, CONFIG).delete()
        } catch (_: Exception) {
        }
    }

    fun guestFile(rootfs: File, guestPath: String): File = File(rootfs, guestPath.removePrefix("/"))

    private fun realDir(dir: File): File {
        if (Files.isSymbolicLink(dir.toPath()) || (dir.exists() && !dir.isDirectory)) dir.delete()
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("could not create ${dir.path}")
        restrict(dir, exec = true)
        return dir
    }

    private fun restrict(file: File, exec: Boolean) {
        file.setReadable(false, false)
        file.setWritable(false, false)
        file.setExecutable(false, false)
        file.setReadable(true, true)
        file.setWritable(true, true)
        if (exec) file.setExecutable(true, true)
    }

    private fun writeAtomicOwnerOnly(file: File, text: String) {
        val tmp = File(file.parentFile, ".${file.name}.dsh-root-${System.nanoTime()}.tmp")
        try {
            tmp.createNewFile()
            restrict(tmp, exec = false)
            tmp.writeText(text)
            if (!tmp.renameTo(file)) {
                Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        } finally {
            if (tmp.exists()) tmp.delete()
        }
    }
}
