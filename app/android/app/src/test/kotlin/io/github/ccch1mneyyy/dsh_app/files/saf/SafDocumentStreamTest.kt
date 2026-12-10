package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafDocumentStreamTest {
    private class MemoryHandle(var data: ByteArray = byteArrayOf()) : SafFileHandle {
        var mode = 0x1a4
        var closed = 0
        var changes = 0
        var readablePrefix = true
        override val canReadPrefix: Boolean get() = readablePrefix
        var readLimit = Int.MAX_VALUE
        val readOffsets = mutableListOf<Long>()
        override fun stat() = SafStat(0x8000 or mode, data.size.toLong(), 0, 1, 2)
        override fun readAt(offset: Long, data: ByteArray, size: Int): Int {
            readOffsets += offset
            if (offset >= this.data.size) return 0
            val count = minOf(size, this.data.size - offset.toInt(), readLimit)
            this.data.copyInto(data, 0, offset.toInt(), offset.toInt() + count)
            return count
        }
        override fun prefix(size: Int) = if (readablePrefix) super.prefix(size) else byteArrayOf()
        override fun writeAt(offset: Long, data: ByteArray, size: Int): Int {
            val end = offset.toInt() + size
            if (this.data.size < end) this.data = this.data.copyOf(end)
            data.copyInto(this.data, offset.toInt(), 0, size)
            return size
        }
        override fun append(data: ByteArray, size: Int) = writeAt(this.data.size.toLong(), data, size)
        override fun truncate(size: Long) { data = data.copyOf(size.toInt()) }
        override fun flush() { }
        override fun chmod(mode: Int) { this.mode = mode; changes++ }
        override fun close() { closed++ }
    }

    private fun workspace(state: SafShareState, enabled: Boolean) = state.setWorkspace(enabled, { true }, {}, {}, {})
    private fun maintenance(state: SafShareState, enabled: Boolean) = state.setRootMaintenance(enabled, {}, { true }, {}, {})

    private fun stream(
        state: SafShareState, handle: MemoryHandle, mode: SafOpenMode = SafOpenMode.READ_WRITE,
        path: String = "/root/workspace/file", safe: () -> Boolean = { true },
        authorize: () -> Unit = {}, unchanged: () -> Boolean = { true },
        scope: SafScope = SafScope.WORKSPACE,
    ) = SafDocumentStream(state, scope, state.generation(scope.id), safe, authorize, unchanged, handle, mode, path)

    @Test fun closeAndReopenShareCannotReviveAnOldDescriptor() {
        val state = SafShareState(workspace = true)
        val handle = MemoryHandle("old".toByteArray())
        val stream = stream(state, handle)
        workspace(state, false)
        workspace(state, true)
        try { stream.write(0, 3, "new".toByteArray()); fail() } catch (_: SecurityException) { }
        try { stream.read(0, 3, ByteArray(3)); fail() } catch (_: SecurityException) { }
        assertEquals("old", String(handle.data))
        stream.close()
        stream.close()
        assertEquals(1, handle.closed)
    }

    @Test fun uriRevocationAndRootReplacementAreCheckedOnExistingDescriptors() {
        val state = SafShareState(workspace = true)
        var allowed = true
        var sameRoot = true
        val handle = MemoryHandle()
        val stream = stream(state, handle, authorize = { if (!allowed) throw SecurityException("revoked") }, unchanged = { sameRoot })
        allowed = false
        try { stream.write(0, 1, byteArrayOf(1)); fail() } catch (_: SecurityException) { }
        allowed = true
        sameRoot = false
        try { stream.size(); fail() } catch (_: SecurityException) { }
        assertTrue(handle.data.isEmpty())
        stream.close()
        assertEquals(1, handle.closed)
    }

    @Test fun unsafeRuntimeRejectsEachRootfsCallback() {
        val state = SafShareState()
        maintenance(state, true)
        var safe = true
        val handle = MemoryHandle()
        val stream = stream(state, handle, scope = SafScope.ROOTFS, safe = { safe })
        safe = false
        try { stream.flush(); fail() } catch (_: SecurityException) { }
        try { stream.write(0, 1, byteArrayOf(1)); fail() } catch (_: SecurityException) { }
        stream.close()
        assertEquals(1, handle.closed)
    }

    @Test fun executableRepairFinishesBeforeMaintenanceCanEnd() {
        val state = SafShareState()
        maintenance(state, true)
        val handle = MemoryHandle()
        val stream = stream(state, handle, path = "/usr/bin/tool", scope = SafScope.ROOTFS)
        stream.write(0, 4, byteArrayOf(0x7f, 0x45, 0x4c, 0x46))
        assertEquals(0x1ed, handle.mode)
        assertEquals(1, handle.changes)
        maintenance(state, false)
        stream.close()
        assertEquals(1, handle.changes)
        assertEquals(1, handle.closed)
    }

    @Test fun appendNeverUsesTheCallersSeekPositionAndCannotRead() {
        val state = SafShareState(workspace = true)
        val handle = MemoryHandle("first".toByteArray())
        val stream = stream(state, handle, SafOpenMode.APPEND)
        stream.write(0, 4, "last".toByteArray())
        assertEquals("firstlast", String(handle.data))
        try { stream.read(0, 1, ByteArray(1)); fail() } catch (_: IllegalArgumentException) { }
        stream.close()
    }

    @Test fun readOnlyAndInvalidRangesCannotModifyTheFile() {
        val state = SafShareState(workspace = true)
        val handle = MemoryHandle("old".toByteArray())
        val read = stream(state, handle, SafOpenMode.READ)
        try { read.write(0, 1, byteArrayOf(1)); fail() } catch (_: IllegalArgumentException) { }
        assertEquals(0, read.read(3, 2, ByteArray(2)))
        try { read.read(-1, 1, ByteArray(1)); fail() } catch (_: IllegalArgumentException) { }
        try { read.read(0, 2, ByteArray(1)); fail() } catch (_: IllegalArgumentException) { }
        assertEquals("old", String(handle.data))
        read.close()
    }

    @Test fun aWriteOnlyLibraryStillGetsFilenameModeRepair() {
        val state = SafShareState()
        maintenance(state, true)
        val handle = MemoryHandle().apply { readablePrefix = false; mode = 0x80 }
        val stream = stream(state, handle, SafOpenMode.WRITE, "/usr/lib/libc.so.6", scope = SafScope.ROOTFS)
        assertEquals(1, stream.write(0, 1, byteArrayOf(1)))
        assertEquals(0x1ed, handle.mode)
        stream.close()
    }

    @Test fun aShortBackendReadFillsTheProxyRequestUntilRealEof() {
        val state = SafShareState(workspace = true)
        val handle = MemoryHandle("abcdefg".toByteArray()).apply { readLimit = 2 }
        val stream = stream(state, handle, SafOpenMode.READ)
        val bytes = ByteArray(8) { '!'.code.toByte() }
        assertEquals(6, stream.read(1, 8, bytes))
        assertEquals("bcdefg!!", String(bytes))
        assertEquals(listOf(1L, 3L, 5L, 7L), handle.readOffsets)
        handle.readOffsets.clear()
        assertEquals(0, stream.read(0, 0, bytes))
        assertTrue(handle.readOffsets.isEmpty())
        stream.close()
    }

    @Test fun shortMagicReadsStillRepairExecutablePermissions() {
        val state = SafShareState()
        maintenance(state, true)
        val handle = MemoryHandle().apply { readLimit = 1 }
        val stream = stream(state, handle, path = "/usr/bin/tool", scope = SafScope.ROOTFS)
        stream.write(0, 4, byteArrayOf(0x7f, 0x45, 0x4c, 0x46))
        assertEquals(0x1ed, handle.mode)
        stream.close()
    }

    @Test fun readableHeadersAreRecognizedAcrossWritesAndDuringAppend() {
        val state = SafShareState()
        maintenance(state, true)
        for (header in listOf(byteArrayOf(0x7f, 0x45, 0x4c, 0x46), "#!".toByteArray())) {
            val handle = MemoryHandle()
            val stream = stream(state, handle, SafOpenMode.WRITE, "/usr/bin/tool", scope = SafScope.ROOTFS)
            val split = header.size / 2
            stream.write(0, split, header.copyOfRange(0, split))
            assertEquals(0x1a4, handle.mode)
            stream.write(split.toLong(), header.size - split, header.copyOfRange(split, header.size))
            assertEquals(0x1ed, handle.mode)
            stream.close()

            val existing = MemoryHandle(header)
            val append = stream(state, existing, SafOpenMode.APPEND, "/usr/bin/tool", scope = SafScope.ROOTFS)
            append.write(0, 1, byteArrayOf(10))
            assertEquals(0x1ed, existing.mode)
            assertArrayEquals(header + byteArrayOf(10), existing.data)
            append.close()
        }
    }

}
