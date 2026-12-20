package io.github.ccch1mneyyy.dsh_app.root

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Length-prefixed 4 MiB framing with leading magic for UID 0 app_process RPC pipes. */
internal object RootWire {
    val magic = "DSH_ROOT_HOST_V1\n".toByteArray(Charsets.US_ASCII)
    const val MAX_FRAME = 4 * 1024 * 1024
    const val MAX_SYNC_SKIP = 8192

    fun write(output: OutputStream, bytes: ByteArray) {
        require(bytes.size <= MAX_FRAME) { "frame too large: ${bytes.size}" }
        val n = bytes.size
        output.write(
            byteArrayOf(
                (n ushr 24).toByte(),
                (n ushr 16).toByte(),
                (n ushr 8).toByte(),
                n.toByte(),
            ),
        )
        output.write(bytes)
        output.flush()
    }

    fun read(input: InputStream): ByteArray? {
        val first = input.read()
        if (first < 0) return null
        val header = ByteArray(4)
        header[0] = first.toByte()
        readFully(input, header, 1)
        val n = ((header[0].toInt() and 0xff) shl 24) or
            ((header[1].toInt() and 0xff) shl 16) or
            ((header[2].toInt() and 0xff) shl 8) or
            (header[3].toInt() and 0xff)
        if (n !in 0..MAX_FRAME) throw IOException("protocolMismatch")
        return ByteArray(n).also { readFully(input, it, 0) }
    }

    /** Skips any leading su/manager noise until [magic] is matched. */
    fun sync(input: InputStream, maxSkip: Int = MAX_SYNC_SKIP) {
        var matched = 0
        repeat(maxSkip) {
            val b = input.read()
            if (b < 0) throw EOFException("transportLost")
            matched = when {
                b.toByte() == magic[matched] -> matched + 1
                b.toByte() == magic[0] -> 1
                else -> 0
            }
            if (matched == magic.size) return
        }
        throw IOException("protocolMismatch")
    }

    fun writeMap(output: OutputStream, message: Map<String, Any?>) {
        val bytes = Json.write(message).toByteArray(Charsets.UTF_8)
        write(output, bytes)
    }

    @Suppress("UNCHECKED_CAST")
    fun readMap(input: InputStream): Map<String, Any?>? {
        val bytes = read(input) ?: return null
        val parsed = try {
            Json.parse(String(bytes, Charsets.UTF_8))
        } catch (_: Exception) {
            throw IOException("protocolMismatch")
        }
        return parsed as? Map<String, Any?> ?: throw IOException("protocolMismatch")
    }

    private fun readFully(input: InputStream, bytes: ByteArray, start: Int) {
        var offset = start
        while (offset < bytes.size) {
            val n = input.read(bytes, offset, bytes.size - offset)
            if (n < 0) throw EOFException("transportLost")
            offset += n
        }
    }
}
