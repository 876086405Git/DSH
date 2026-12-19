package io.github.ccch1mneyyy.dsh_app.root

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.phone.background.RootProcess
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread

internal class RootPtyException(val code: String, override val message: String = code) : Exception(message)

/** Binary framing codec shared with native `libdsh-pty.so` (`runtime/root-pty/dsh_pty.c`). */
internal object RootPtyProtocol {
    val MAGIC = "DSH_ROOT_PTY_V1\n".toByteArray(Charsets.US_ASCII)
    const val TYPE_DATA: Byte = 0x01
    const val TYPE_RESIZE: Byte = 0x02
    const val TYPE_READY: Byte = 0x02
    const val TYPE_SIGNAL: Byte = 0x03
    const val TYPE_EXIT: Byte = 0x03
    const val TYPE_CLOSE: Byte = 0x04

    const val MAX_IN_FRAME = 65536
    const val MAX_OUT_FRAME = 65536
    const val MAX_SYNC_SKIP = 8192

    val ALLOWED_SIGNALS = setOf(1, 2, 3, 9, 15, 20)

    data class Frame(val type: Byte, val payload: ByteArray)
    data class Ready(val uid: Int, val childPid: Int)
    data class Exit(val exitCode: Int, val termSignal: Int)

    fun syncMagic(input: InputStream, maxSkip: Int = MAX_SYNC_SKIP) {
        var matched = 0
        repeat(maxSkip) {
            val b = input.read()
            if (b < 0) throw EOFException("ptyDisconnected")
            matched = when {
                b.toByte() == MAGIC[matched] -> matched + 1
                b.toByte() == MAGIC[0] -> 1
                else -> 0
            }
            if (matched == MAGIC.size) return
        }
        throw IOException("ptyProtocolMismatch")
    }

    fun writeFrame(output: OutputStream, type: Byte, payload: ByteArray) {
        require(payload.size <= MAX_IN_FRAME) { "PTY frame too large" }
        val len = payload.size
        val header = byteArrayOf(
            type,
            (len ushr 24).toByte(),
            (len ushr 16).toByte(),
            (len ushr 8).toByte(),
            len.toByte(),
        )
        output.write(header)
        if (len > 0) output.write(payload)
        output.flush()
    }

    fun readFrame(input: InputStream): Frame? {
        val typeInt = input.read()
        if (typeInt < 0) return null
        val lenBytes = ByteArray(4)
        readFully(input, lenBytes)
        val len = ((lenBytes[0].toInt() and 0xff) shl 24) or
            ((lenBytes[1].toInt() and 0xff) shl 16) or
            ((lenBytes[2].toInt() and 0xff) shl 8) or
            (lenBytes[3].toInt() and 0xff)
        if (len !in 0..MAX_OUT_FRAME) throw IOException("ptyProtocolMismatch")
        val payload = ByteArray(len)
        if (len > 0) readFully(input, payload)
        return Frame(typeInt.toByte(), payload)
    }

    fun encodeResize(cols: Int, rows: Int, xpx: Int = 0, ypx: Int = 0): ByteArray {
        val c = cols.coerceIn(2, 500)
        val r = rows.coerceIn(1, 200)
        val x = xpx.coerceIn(0, 65535)
        val y = ypx.coerceIn(0, 65535)
        return byteArrayOf(
            (c ushr 8).toByte(), c.toByte(),
            (r ushr 8).toByte(), r.toByte(),
            (x ushr 8).toByte(), x.toByte(),
            (y ushr 8).toByte(), y.toByte(),
        )
    }

    fun encodeSignal(signal: Int): ByteArray {
        require(signal in ALLOWED_SIGNALS) { "Unsupported PTY signal: $signal" }
        return byteArrayOf(signal.toByte())
    }

    fun decodeReady(payload: ByteArray): Ready? {
        if (payload.size != 8) return null
        return Ready(readBeInt(payload, 0), readBeInt(payload, 4))
    }

    fun decodeExit(payload: ByteArray): Exit? {
        if (payload.size != 8) return null
        return Exit(readBeInt(payload, 0), readBeInt(payload, 4))
    }

    fun buildSuCommand(helperPath: String, shell: String, cwd: String, cols: Int, rows: Int): List<String> {
        require(helperPath.startsWith('/') && '\u0000' !in helperPath)
        require(shell.startsWith('/') && '\u0000' !in shell)
        require(cwd.startsWith('/') && '\u0000' !in cwd)
        val c = cols.coerceIn(2, 500)
        val r = rows.coerceIn(1, 200)
        val cmd = "exec ${quote(helperPath)} --shell ${quote(shell)} --cwd ${quote(cwd)} --cols $c --rows $r"
        return listOf("su", "-c", cmd)
    }

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"

    private fun readBeInt(b: ByteArray, off: Int): Int =
        ((b[off].toInt() and 0xff) shl 24) or
            ((b[off + 1].toInt() and 0xff) shl 16) or
            ((b[off + 2].toInt() and 0xff) shl 8) or
            (b[off + 3].toInt() and 0xff)

    private fun readFully(input: InputStream, buf: ByteArray) {
        var off = 0
        while (off < buf.size) {
            val n = input.read(buf, off, buf.size - off)
            if (n < 0) throw EOFException("ptyDisconnected")
            off += n
        }
    }
}

/** Fixed-capacity circular byte buffer retaining the most recent [capacity] bytes for re-attach replay. */
internal class ByteRingBuffer(val capacity: Int = 256 * 1024) {
    private val buf = ByteArray(capacity)
    private var start = 0
    private var size = 0

    @Synchronized
    fun append(data: ByteArray, offset: Int = 0, length: Int = data.size) {
        if (length <= 0) return
        if (length >= capacity) {
            System.arraycopy(data, offset + length - capacity, buf, 0, capacity)
            start = 0
            size = capacity
            return
        }
        val overflow = (size + length) - capacity
        if (overflow > 0) {
            start = (start + overflow) % capacity
            size -= overflow
        }
        val writePos = (start + size) % capacity
        val first = minOf(length, capacity - writePos)
        System.arraycopy(data, offset, buf, writePos, first)
        if (first < length) {
            System.arraycopy(data, offset + first, buf, 0, length - first)
        }
        size += length
    }

    @Synchronized
    fun snapshot(): ByteArray {
        val out = ByteArray(size)
        if (size == 0) return out
        val first = minOf(size, capacity - start)
        System.arraycopy(buf, start, out, 0, first)
        if (first < size) {
            System.arraycopy(buf, 0, out, first, size - first)
        }
        return out
    }

    @Synchronized
    fun currentSize(): Int = size
}

/**
 * Manages interactive UID 0 PTY sessions backed by `libdsh-pty.so`.
 *
 * Enforces concurrency cap (4), 256 KiB scrollback ring per session, 16ms/16 KiB output batching,
 * 512 KiB backpressure, raw byte streaming (for cross-chunk UTF-8 decoding in xterm), and instant
 * full-process-group teardown on plugin revocation or safe mode.
 */
internal class RootPtyManager(
    private val context: Context,
    private val isGateUnlocked: () -> Boolean,
    private val onEvent: (Map<String, Any?>, () -> Unit) -> Unit,
    private val helperFileProvider: () -> File = { File(context.applicationInfo.nativeLibraryDir, "libdsh-pty.so") },
    private val spawn: (List<String>) -> Process = RootProcess::startSu,
    private val commandBuilder: (String, String, String, Int, Int) -> List<String> = RootPtyProtocol::buildSuCommand,
) {
    private class PtySession(
        val id: String,
        val shellPath: String,
        val shellName: String,
        val cwd: String,
        var cols: Int,
        var rows: Int,
        var title: String,
        val process: Process,
        val childPid: Int,
    ) {
        val lock = Any()
        val writeLock = Any()
        val backpressure = Object()
        val scrollback = ByteRingBuffer(SCROLLBACK_BYTES)
        val batch = ByteArrayOutputStream(BATCH_MAX_BYTES)
        var pendingDeliverBytes = 0
        var outputSeq = 0L
        var state = "running"
        var exitCode: Int? = null
        var error: String? = null
        var attachmentId: String? = null
        val closed = AtomicBoolean(false)

        fun infoMap(): Map<String, Any?> = synchronized(lock) {
            linkedMapOf(
                "id" to id,
                "title" to title,
                "shell" to mapOf("path" to shellPath, "name" to shellName, "args" to emptyList<String>()),
                "cwd" to cwd,
                "cols" to cols,
                "rows" to rows,
                "state" to state,
                "exitCode" to exitCode,
                "error" to error,
                "origin" to "user",
            )
        }
    }

    private val sessions = ConcurrentHashMap<String, PtySession>()
    private val closedIds = ConcurrentHashMap.newKeySet<String>()
    private val flusher = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "dsh-root-pty-flush").apply { isDaemon = true }
    }
    private val emitCounter = AtomicLong(0L)

    fun helperAvailable(): Boolean {
        val f = runCatching { helperFileProvider() }.getOrNull() ?: return false
        return f.isFile && f.canExecute()
    }

    fun activeCount(): Int = sessions.values.count { s -> synchronized(s.lock) { s.state == "running" } }

    fun retain(id: String): Boolean = isGateUnlocked() && sessions.containsKey(id)

    fun environment(): Map<String, Any?> = mapOf(
        "cwd" to DEFAULT_CWD,
        "maxInputBytes" to RootPtyProtocol.MAX_IN_FRAME,
        "maxBufferedBytes" to MAX_PENDING_BYTES,
        "maxCols" to 500,
        "maxRows" to 200,
        "scrollback" to 1000,
    )

    fun shells(): List<Map<String, Any?>> {
        val candidates = listOf(
            "/system/bin/sh" to "sh",
            "/system/xbin/bash" to "bash",
            "/data/adb/magisk/busybox" to "busybox",
        )
        val found = candidates.filter { (path, _) ->
            val f = File(path)
            f.isFile && f.canExecute()
        }.map { (path, name) ->
            mapOf("path" to path, "name" to name, "args" to emptyList<String>())
        }
        return if (found.isNotEmpty()) found else listOf(
            mapOf("path" to DEFAULT_SHELL, "name" to "sh", "args" to emptyList<String>()),
        )
    }

    fun list(): List<Map<String, Any?>> = sessions.values.map { it.infoMap() }

    fun create(
        id: String,
        cols: Int = 80,
        rows: Int = 24,
        shellPath: String? = null,
        cwd: String? = null,
    ): Map<String, Any?> {
        if (!isGateUnlocked()) throw RootPtyException(RootAccessGate.REASON_PLUGIN_REQUIRED)
        if (!id.matches(ID_REGEX)) throw RootPtyException("invalidArguments")
        if (id in closedIds) throw RootPtyException("terminalClosed")
        sessions[id]?.let { return it.infoMap() }

        val helper = helperFileProvider()
        if (!helper.isFile || !helper.canExecute()) throw RootPtyException("ptyHelperNotBundled")

        synchronized(sessions) {
            sessions[id]?.let { return it.infoMap() }
            if (activeCount() >= MAX_PTYS) throw RootPtyException("maxPtysReached")
        }

        val resolvedShell = (shellPath?.takeIf { it.startsWith('/') && '\u0000' !in it }) ?: DEFAULT_SHELL
        val resolvedCwd = (cwd?.takeIf { it.startsWith('/') && '\u0000' !in it }) ?: DEFAULT_CWD
        val c = cols.coerceIn(2, 500)
        val r = rows.coerceIn(1, 200)
        val cmd = commandBuilder(helper.path, resolvedShell, resolvedCwd, c, r)
        val proc = try {
            spawn(cmd)
        } catch (_: Exception) {
            throw RootPtyException("rootStartFailed")
        }

        // Drain su stderr continuously so root-manager banners never block the helper.
        thread(isDaemon = true, name = "dsh-root-pty-err-$id") {
            runCatching {
                val err = proc.errorStream
                val buf = ByteArray(2048)
                while (err.read(buf) >= 0) {
                }
            }
        }

        val ready = awaitReady(proc) ?: run {
            destroyProcess(proc)
            throw RootPtyException("denied")
        }
        if (ready.uid != 0 || ready.childPid <= 1) {
            destroyProcess(proc)
            throw RootPtyException("denied")
        }

        val shellName = resolvedShell.substringAfterLast('/').ifEmpty { "sh" }
        val session = PtySession(
            id = id,
            shellPath = resolvedShell,
            shellName = shellName,
            cwd = resolvedCwd,
            cols = c,
            rows = r,
            title = "root@$shellName",
            process = proc,
            childPid = ready.childPid,
        )
        synchronized(sessions) {
            if (!isGateUnlocked() || id in closedIds || activeCount() >= MAX_PTYS) {
                destroyProcess(proc)
                throw RootPtyException(if (!isGateUnlocked()) RootAccessGate.REASON_PLUGIN_REQUIRED else "maxPtysReached")
            }
            val existing = sessions.putIfAbsent(id, session)
            if (existing != null) {
                destroyProcess(proc)
                return existing.infoMap()
            }
        }

        startReader(session)
        return session.infoMap()
    }

    fun rename(id: String, title: String): Boolean {
        val session = sessions[id] ?: return false
        val clean = title.trim().take(64)
        if (clean.isEmpty()) return false
        val info: Map<String, Any?>
        val writable: Boolean
        synchronized(session.lock) {
            session.title = clean
            info = session.infoMap()
            writable = session.state == "running"
        }
        emitState(id, info, writable, null)
        return true
    }

    fun attach(id: String): Map<String, Any?> {
        if (!isGateUnlocked()) throw RootPtyException(RootAccessGate.REASON_PLUGIN_REQUIRED)
        val session = sessions[id] ?: throw RootPtyException("notFound")
        val attachId = UUID.randomUUID().toString()
        val snapBytes: ByteArray
        val seq: Long
        val info: Map<String, Any?>
        val writable: Boolean
        synchronized(session.lock) {
            flushBatchLocked(session, forceDropToRingOnly = true)
            session.attachmentId = attachId
            snapBytes = session.scrollback.snapshot()
            seq = session.outputSeq
            info = session.infoMap()
            writable = session.state == "running"
        }
        return linkedMapOf(
            "attachmentId" to attachId,
            "sequence" to seq,
            "snapshot" to snapBytes,
            "info" to info,
            "writable" to writable,
        )
    }

    fun detach(id: String, attachmentId: String? = null): Boolean {
        val session = sessions[id] ?: return false
        synchronized(session.lock) {
            if (attachmentId == null || session.attachmentId == attachmentId) {
                session.attachmentId = null
            }
        }
        return true
    }

    fun write(id: String, data: ByteArray): Boolean {
        if (!isGateUnlocked()) return false
        val session = sessions[id] ?: return false
        if (synchronized(session.lock) { session.state != "running" || session.closed.get() }) return false
        return try {
            synchronized(session.writeLock) {
                var off = 0
                while (off < data.size) {
                    val chunkLen = minOf(RootPtyProtocol.MAX_IN_FRAME, data.size - off)
                    val slice = if (off == 0 && chunkLen == data.size) data else data.copyOfRange(off, off + chunkLen)
                    RootPtyProtocol.writeFrame(session.process.outputStream, RootPtyProtocol.TYPE_DATA, slice)
                    off += chunkLen
                }
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun resize(id: String, cols: Int, rows: Int, xpx: Int = 0, ypx: Int = 0): Boolean {
        if (!isGateUnlocked()) return false
        val session = sessions[id] ?: return false
        val c = cols.coerceIn(2, 500)
        val r = rows.coerceIn(1, 200)
        if (synchronized(session.lock) { session.state != "running" || session.closed.get() }) return false
        return try {
            synchronized(session.writeLock) {
                RootPtyProtocol.writeFrame(
                    session.process.outputStream,
                    RootPtyProtocol.TYPE_RESIZE,
                    RootPtyProtocol.encodeResize(c, r, xpx, ypx),
                )
            }
            synchronized(session.lock) {
                session.cols = c
                session.rows = r
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun signal(id: String, sig: Int): Boolean {
        if (!isGateUnlocked() || sig !in RootPtyProtocol.ALLOWED_SIGNALS) return false
        val session = sessions[id] ?: return false
        if (synchronized(session.lock) { session.state != "running" || session.closed.get() }) return false
        return try {
            synchronized(session.writeLock) {
                RootPtyProtocol.writeFrame(
                    session.process.outputStream,
                    RootPtyProtocol.TYPE_SIGNAL,
                    RootPtyProtocol.encodeSignal(sig),
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun close(id: String): Boolean {
        closedIds += id
        val session = sessions.remove(id) ?: return false
        terminateSession(session, reason = "closed", graceful = true)
        onEvent(mapOf("kind" to "pty", "type" to "closed", "id" to id, "reason" to "closed")) {}
        return true
    }

    /** Immediately tears down every live root PTY process group (e.g. plugin uninstall / safe mode). */
    fun killAll(reason: String = "revoked") {
        val list = ArrayList(sessions.values)
        sessions.clear()
        for (session in list) {
            closedIds += session.id
            terminateSession(session, reason = reason, graceful = false)
            onEvent(mapOf("kind" to "pty", "type" to "closed", "id" to session.id, "reason" to reason)) {}
        }
    }

    private fun terminateSession(session: PtySession, reason: String, graceful: Boolean) {
        if (!session.closed.compareAndSet(false, true)) return
        val info: Map<String, Any?>
        synchronized(session.lock) {
            if (session.state == "running") {
                session.state = "exited"
                session.error = reason
            }
            info = session.infoMap()
        }
        synchronized(session.backpressure) {
            session.pendingDeliverBytes = 0
            session.backpressure.notifyAll()
        }
        emitState(session.id, info, writable = false, reason = reason)
        thread(isDaemon = true, name = "dsh-root-pty-close-${session.id}") {
            if (graceful) {
                runCatching {
                    synchronized(session.writeLock) {
                        RootPtyProtocol.writeFrame(session.process.outputStream, RootPtyProtocol.TYPE_CLOSE, ByteArray(0))
                    }
                }
                runCatching { session.process.waitFor(600L, TimeUnit.MILLISECONDS) }
            }
            // Closing stdin triggers immediate SIGKILL of -child_pid in UID 0 libdsh-pty.so.
            destroyProcess(session.process)
        }
    }

    private fun awaitReady(proc: Process): RootPtyProtocol.Ready? {
        val exec = Executors.newSingleThreadExecutor { r ->
            Thread(r, "dsh-root-pty-ready").apply { isDaemon = true }
        }
        val future = exec.submit<RootPtyProtocol.Ready?> {
            RootPtyProtocol.syncMagic(proc.inputStream)
            val frame = RootPtyProtocol.readFrame(proc.inputStream) ?: return@submit null
            if (frame.type != RootPtyProtocol.TYPE_READY) return@submit null
            RootPtyProtocol.decodeReady(frame.payload)
        }
        return try {
            future.get(INITIAL_READY_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            future.cancel(true)
            null
        } finally {
            exec.shutdownNow()
        }
    }

    private fun startReader(session: PtySession) {
        val periodic = flusher.scheduleWithFixedDelay(
            { flushSession(session) },
            BATCH_INTERVAL_MS,
            BATCH_INTERVAL_MS,
            TimeUnit.MILLISECONDS,
        )
        thread(isDaemon = true, name = "dsh-root-pty-read-${session.id}") {
            var exitInfo: RootPtyProtocol.Exit? = null
            try {
                while (!session.closed.get()) {
                    // Backpressure: pause reading PTY output when downstream queue exceeds 512 KiB.
                    synchronized(session.backpressure) {
                        while (!session.closed.get() && session.pendingDeliverBytes >= MAX_PENDING_BYTES) {
                            session.backpressure.wait(50L)
                        }
                    }
                    val frame = RootPtyProtocol.readFrame(session.process.inputStream) ?: break
                    when (frame.type) {
                        RootPtyProtocol.TYPE_DATA -> {
                            if (frame.payload.isEmpty()) continue
                            val immediateFlush = synchronized(session.lock) {
                                session.batch.write(frame.payload)
                                session.batch.size() >= BATCH_MAX_BYTES
                            }
                            if (immediateFlush) flushSession(session)
                        }
                        RootPtyProtocol.TYPE_EXIT -> {
                            exitInfo = RootPtyProtocol.decodeExit(frame.payload)
                            break
                        }
                    }
                }
            } catch (_: Exception) {
            } finally {
                periodic.cancel(false)
                flushSession(session)
                val info: Map<String, Any?>
                val shouldEmit: Boolean
                synchronized(session.lock) {
                    if (session.state == "running") {
                        session.state = "exited"
                        session.exitCode = exitInfo?.exitCode ?: runCatching { session.process.exitValue() }.getOrNull()
                        if (exitInfo != null && exitInfo.termSignal != 0 && session.error == null) {
                            session.error = "signal:${exitInfo.termSignal}"
                        }
                        shouldEmit = true
                    } else {
                        shouldEmit = false
                    }
                    info = session.infoMap()
                }
                if (shouldEmit) {
                    emitState(session.id, info, writable = false, reason = session.error)
                }
                destroyProcess(session.process)
            }
        }
    }

    private fun flushSession(session: PtySession) {
        synchronized(session.lock) {
            if (session.batch.size() == 0) return
            val chunk = session.batch.toByteArray()
            session.batch.reset()
            session.scrollback.append(chunk)
            val attachId = session.attachmentId ?: return
            session.outputSeq++
            val seq = session.outputSeq
            val chunkSize = chunk.size
            val released = AtomicBoolean(false)
            val onDelivered = {
                if (released.compareAndSet(false, true)) {
                    synchronized(session.backpressure) {
                        session.pendingDeliverBytes = (session.pendingDeliverBytes - chunkSize).coerceAtLeast(0)
                        if (session.pendingDeliverBytes <= MAX_PENDING_BYTES / 2) {
                            session.backpressure.notifyAll()
                        }
                    }
                }
            }
            synchronized(session.backpressure) {
                session.pendingDeliverBytes += chunkSize
            }
            emitCounter.incrementAndGet()
            val event = mapOf(
                "kind" to "pty",
                "type" to "output",
                "id" to session.id,
                "attachmentId" to attachId,
                "sequence" to seq,
                "bytes" to chunk,
            )
            // Keep outputSeq++ and non-blocking event enqueue serialized under session.lock so
            // concurrent reader/timer flushes can never enqueue out-of-order sequences.
            try {
                onEvent(event, onDelivered)
            } catch (_: Throwable) {
                onDelivered()
            }
        }
    }

    private fun flushBatchLocked(session: PtySession, forceDropToRingOnly: Boolean) {
        if (session.batch.size() == 0) return
        val bytes = session.batch.toByteArray()
        session.batch.reset()
        session.scrollback.append(bytes)
        if (!forceDropToRingOnly) session.outputSeq++
    }

    private fun emitState(id: String, info: Map<String, Any?>, writable: Boolean, reason: String?) {
        val event = linkedMapOf<String, Any?>(
            "kind" to "pty",
            "type" to "state",
            "id" to id,
            "info" to info,
            "writable" to writable,
        )
        if (reason != null) event["reason"] = reason
        onEvent(event) {}
    }

    private fun destroyProcess(proc: Process) {
        runCatching { proc.outputStream.close() }
        runCatching { proc.destroyForcibly() }
        runCatching { proc.inputStream.close() }
        runCatching { proc.errorStream.close() }
    }

    companion object {
        const val MAX_PTYS = 4
        const val SCROLLBACK_BYTES = 256 * 1024
        const val BATCH_MAX_BYTES = 16 * 1024
        const val BATCH_INTERVAL_MS = 16L
        const val MAX_PENDING_BYTES = 512 * 1024
        const val INITIAL_READY_TIMEOUT_MS = 30_000L
        const val DEFAULT_SHELL = "/system/bin/sh"
        const val DEFAULT_CWD = "/data/local/tmp"
        private val ID_REGEX = Regex("[a-zA-Z0-9_-]{1,128}")
    }
}
