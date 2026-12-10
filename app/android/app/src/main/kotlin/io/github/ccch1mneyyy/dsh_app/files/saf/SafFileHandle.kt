package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.Closeable

/** An opened ordinary inode. Name changes cannot redirect these operations. */
interface SafFileHandle : Closeable {
    val canReadPrefix: Boolean get() = true
    fun stat(): SafStat
    fun readAt(offset: Long, data: ByteArray, size: Int): Int
    fun readFullyAt(offset: Long, data: ByteArray, size: Int): Int {
        var done = 0
        var remainder: ByteArray? = null
        while (done < size) {
            val buffer = if (done == 0) data else remainder ?: ByteArray(size - done).also { remainder = it }
            val count = readAt(offset + done, buffer, size - done)
            if (count <= 0) break
            if (done != 0) buffer.copyInto(data, done, 0, count)
            done += count
        }
        return done
    }
    fun writeAt(offset: Long, data: ByteArray, size: Int): Int
    fun append(data: ByteArray, size: Int): Int
    fun truncate(size: Long)
    fun flush()
    fun chmod(mode: Int)
    fun prefix(size: Int): ByteArray {
        val bytes = ByteArray(size)
        return bytes.copyOf(readFullyAt(0, bytes, size))
    }
}
