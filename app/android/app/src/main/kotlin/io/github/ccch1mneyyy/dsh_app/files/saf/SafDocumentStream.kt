package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.Closeable

/** Each backend I/O is admitted again; reopening a share never revives an old descriptor. */
class SafDocumentStream(
    private val state: SafShareState,
    private val scope: SafScope,
    private val generation: Long,
    private val rootSafe: () -> Boolean,
    private val authorize: () -> Unit,
    private val stillCurrent: () -> Boolean,
    private val handle: SafFileHandle,
    private val mode: SafOpenMode,
    private val guestPath: String,
) : Closeable {
    private var closed = false

    private fun <T> access(action: () -> T): T = state.withAccess(scope.id, rootSafe, generation) {
        check(!closed) { "Document is closed" }
        if (!stillCurrent()) throw SecurityException("The document has changed")
        authorize()
        action()
    }

    @Synchronized fun size(): Long = access { handle.stat().size }

    @Synchronized fun read(offset: Long, size: Int, data: ByteArray): Int = access {
        require(mode == SafOpenMode.READ || mode == SafOpenMode.READ_WRITE || mode == SafOpenMode.READ_WRITE_TRUNCATE) {
            "Document was not opened for reading"
        }
        checkRange(offset, size, data)
        handle.readFullyAt(offset, data, size)
    }

    @Synchronized fun write(offset: Long, size: Int, data: ByteArray): Int = access {
        require(mode.writable) { "Document was not opened for writing" }
        checkRange(offset, size, data)
        val inherited = handle.stat().permissionBits
        val count = if (mode.append) handle.append(data, size) else handle.writeAt(offset, data, size)
        applyMode(inherited)
        count
    }

    @Synchronized fun flush() = access { handle.flush() }

    private fun applyMode(inherited: Int? = null) {
        val current = handle.stat().permissionBits
        val prefix = if (SafPermissionPolicy.needsContent(guestPath)) {
            handle.prefix(4)
        } else byteArrayOf()
        val next = SafPermissionPolicy.mode(guestPath, false, inherited ?: current, prefix)
        if (next != current) handle.chmod(next)
    }

    @Synchronized override fun close() {
        if (closed) return
        try {
            try { access { if (mode.writable) applyMode() } } catch (_: SecurityException) {
                // Every write repairs its mode before releasing the gate; release may arrive late.
            }
        } finally {
            closed = true
            handle.close()
        }
    }

    private fun checkRange(offset: Long, size: Int, data: ByteArray) {
        require(offset >= 0 && size in 0..data.size && offset <= Long.MAX_VALUE - size) { "Invalid document I/O range" }
    }
}
