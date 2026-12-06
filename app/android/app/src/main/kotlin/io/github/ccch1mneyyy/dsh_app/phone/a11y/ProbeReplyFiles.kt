package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.io.File

/** Install the optional image before the sequence header in last.txt. Service rebinding may overlap an old call. */
internal class ProbeReplyFiles(private val dir: File, private val current: () -> Boolean = { true }) {
    companion object {
        // Only local file writers take this lock. No owner, permission, or device operation runs under it.
        private val files = Any()
    }

    /** Existing text-only diagnostic/material producers retain their exact bytes and do not touch the image. */
    fun publishText(bytes: ByteArray): Boolean = synchronized(files) {
        if (!current()) return false
        val tmp = File(dir, "last.tmp")
        try {
            tmp.writeBytes(bytes)
            check(tmp.renameTo(File(dir, "last.txt")))
            true
        } finally { tmp.delete() }
    }

    fun publish(seq: Int, cmd: String, elapsed: () -> Long, failed: () -> Unit, read: () -> Pair<String, ByteArray?>) {
        val textFile = File(dir, "last.txt")
        val imageFile = File(dir, "last.jpg")
        val textTemp = File(dir, "last.tmp")
        val imageTemp = File(dir, "last-image.tmp")
        try {
            synchronized(files) {
                if (!current()) return
                check(!textFile.exists() || textFile.delete())
                check(!imageFile.exists() || imageFile.delete())
            }
            val (body, image) = read()
            synchronized(files) {
                if (!current()) return
                try {
                    if (image != null) imageTemp.writeBytes(image)
                    textTemp.writeText("seq=$seq cmd=$cmd ms=${elapsed()}\n$body\n")
                    if (image != null) check(imageTemp.renameTo(imageFile))
                    check(textTemp.renameTo(textFile))
                } finally {
                    imageTemp.delete()
                    textTemp.delete()
                }
            }
        } catch (_: Exception) {
            runCatching(failed)
            synchronized(files) {
                if (!current()) return
                imageFile.delete()
                textFile.delete()
                try {
                    textTemp.writeText("seq=$seq cmd=$cmd ms=${elapsed()}\nok=false\n")
                    check(textTemp.renameTo(textFile))
                } catch (_: Exception) {
                    // Filesystem unavailable; never expose the exception or retry the phone action.
                } finally {
                    textTemp.delete()
                }
            }
        }
    }
}
