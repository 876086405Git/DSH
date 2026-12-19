package io.github.ccch1mneyyy.dsh_app.root

import android.os.Build
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileDescriptor
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Base64
import java.util.Locale
import java.util.UUID

/** Pure POSIX filesystem operations abstracted for Android Os + JVM unit testing. */
internal interface RootFsOps {
    data class Stat(
        val type: String,
        val size: Long,
        val mode: Int,
        val uid: Int,
        val gid: Int,
        val mtimeMs: Long,
    )

    interface OpenFile : AutoCloseable {
        fun fstat(): Stat
        fun seek(offset: Long): Boolean
        fun read(buffer: ByteArray, offset: Int, length: Int): Int
        fun write(buffer: ByteArray, offset: Int, length: Int): Int
        fun fchmod(mode: Int)
        fun fchown(uid: Int, gid: Int)
        fun fsync()
    }

    fun lstat(path: String): Stat?
    fun stat(path: String): Stat?
    fun readlink(path: String): String?
    fun getSelinux(path: String): String?
    fun setSelinux(path: String, context: String)
    fun listNames(path: String): List<String>
    fun openRead(path: String): OpenFile
    fun openWrite(path: String, create: Boolean, exclusive: Boolean, truncate: Boolean, mode: Int): OpenFile
    fun mkdir(path: String, mode: Int)
    fun chmod(path: String, mode: Int)
    fun chown(path: String, uid: Int, gid: Int)
    fun rename(from: String, to: String)
    fun remove(path: String)
}

internal class RootFsError(val code: String, override val message: String) : Exception(message)

/**
 * Direct POSIX filesystem service run inside UID 0 [RootHostMain] (zero shell interpolation).
 *
 * Handles Android virtual filesystems (`/proc`, `/sys`) where `st_size == 0` requires sequential
 * `read()` and writes must bypass atomic `rename()`, blocks raw block devices under `/dev/block`
 * and refuses deleting protected root/system mountpoints.
 */
internal class RootFsService(private val ops: RootFsOps = AndroidOsRootFsOps) {
    fun stat(path: String, followSymlinks: Boolean = false): Map<String, Any?> {
        val raw = requirePath(path)
        val realPath = resolveRealPath(raw, followLeaf = followSymlinks)
        val st = (if (followSymlinks) ops.stat(realPath) else ops.lstat(realPath))
            ?: throw RootFsError("notFound", "Path not found")
        val linkTarget = if (!followSymlinks && st.type == "symlink") runCatching { ops.readlink(realPath) }.getOrNull() else null
        val selinux = runCatching { ops.getSelinux(realPath) }.getOrNull()
        return linkedMapOf<String, Any?>(
            "path" to realPath,
            "type" to st.type,
            "size" to st.size,
            "mode" to formatOctalMode(st.mode),
            "uid" to st.uid,
            "gid" to st.gid,
            "mtimeMs" to st.mtimeMs,
        ).apply {
            if (linkTarget != null) put("linkTarget", linkTarget)
            if (selinux != null) put("selinux", selinux)
        }
    }

    fun list(path: String, limit: Int = DEFAULT_LIST_LIMIT, cursor: Int = 0): Map<String, Any?> {
        val raw = requirePath(path)
        if (cursor < 0) throw RootFsError("invalid", "Cursor must be >= 0")
        val realPath = resolveRealPath(raw, followLeaf = true)
        val st = ops.stat(realPath) ?: throw RootFsError("notFound", "Directory not found")
        if (st.type != "dir") throw RootFsError("notDirectory", "Path is not a directory")
        val bounded = limit.coerceIn(1, MAX_LIST_LIMIT)
        val names = ops.listNames(realPath).sorted()
        val start = cursor.coerceAtMost(names.size)
        val end = (start + bounded).coerceAtMost(names.size)
        val prefix = if (realPath == "/") "/" else "$realPath/"
        val entries = ArrayList<Map<String, Any?>>(end - start)
        for (i in start until end) {
            val name = names[i]
            val childPath = prefix + name
            val childStat = runCatching { ops.lstat(childPath) }.getOrNull()
            val linkTarget = if (childStat?.type == "symlink") runCatching { ops.readlink(childPath) }.getOrNull() else null
            val entry = linkedMapOf<String, Any?>(
                "name" to name,
                "type" to (childStat?.type ?: "other"),
                "size" to (childStat?.size ?: 0L),
                "mode" to formatOctalMode(childStat?.mode ?: 0),
                "mtimeMs" to (childStat?.mtimeMs ?: 0L),
            )
            if (linkTarget != null) entry["linkTarget"] = linkTarget
            entries += entry
        }
        val hasMore = end < names.size
        return linkedMapOf(
            "path" to realPath,
            "entries" to entries,
            "hasMore" to hasMore,
            "nextCursor" to if (hasMore) end else null,
        )
    }

    fun read(
        path: String,
        offset: Long = 0L,
        maxBytes: Int = DEFAULT_READ_BYTES,
        encoding: String = "auto",
    ): Map<String, Any?> {
        val raw = requirePath(path)
        if (offset < 0L) throw RootFsError("invalid", "Offset must be >= 0")
        if (encoding !in setOf("auto", "utf8", "base64")) throw RootFsError("invalid", "Unsupported encoding")
        val limit = maxBytes.coerceIn(1, MAX_CHUNK_BYTES)
        val realPath = resolveRealPath(raw, followLeaf = true)
        if (isBlockedBlockPath(realPath)) {
            throw RootFsError("blockedDevice", "Block device access is not allowed")
        }

        ops.openRead(realPath).use { file ->
            val st = file.fstat()
            when (st.type) {
                "dir" -> throw RootFsError("isDirectory", "Path is a directory")
                "block" -> throw RootFsError("blockedDevice", "Block device access is not allowed")
                "fifo", "socket" -> throw RootFsError("unsupportedFileType", "Unsupported special file")
            }
            if (offset > 0L) {
                if (!file.seek(offset)) {
                    // Virtual files like /proc may return ESPIPE on lseek; skip sequentially.
                    var skipped = 0L
                    val discard = ByteArray(8192)
                    while (skipped < offset) {
                        val want = minOf(discard.size.toLong(), offset - skipped).toInt()
                        val n = file.read(discard, 0, want)
                        if (n <= 0) break
                        skipped += n
                    }
                }
            }
            // Sequential read handles /proc and /sys files whose st_size is 0; probe 1 extra byte for EOF.
            val out = ByteArrayOutputStream(minOf(limit, 64 * 1024))
            val buf = ByteArray(minOf(16 * 1024, limit + 1))
            var eof = false
            var probeExtra = false
            while (out.size() < limit) {
                val remaining = limit - out.size()
                val n = file.read(buf, 0, minOf(buf.size, remaining))
                if (n <= 0) {
                    eof = true
                    break
                }
                out.write(buf, 0, n)
            }
            if (!eof) {
                val extra = file.read(buf, 0, 1)
                if (extra <= 0) eof = true else probeExtra = true
            }
            val rawBytes = out.toByteArray()
            val (actualEncoding, isBinary, text) = encodePayload(rawBytes, encoding)
            return linkedMapOf(
                "path" to realPath,
                "data" to text,
                "encoding" to actualEncoding,
                "bytes" to rawBytes.size,
                "offset" to offset,
                "nextOffset" to (offset + rawBytes.size),
                "eof" to (eof && !probeExtra),
                "isBinary" to isBinary,
            )
        }
    }

    fun write(
        path: String,
        data: String,
        encoding: String = "utf8",
        offset: Long = 0L,
        truncate: Boolean = true,
        mode: Int? = null,
        createParents: Boolean = false,
        atomic: Boolean = true,
    ): Map<String, Any?> {
        val raw = requirePath(path)
        if (offset < 0L) throw RootFsError("invalid", "Offset must be >= 0")
        if (mode != null && mode !in 0..0xFFF) throw RootFsError("invalid", "Invalid file mode")
        val noFollowReal = resolveRealPath(raw, followLeaf = false)
        val followReal = resolveRealPath(raw, followLeaf = true)
        if (isBlockedBlockPath(noFollowReal) || isBlockedBlockPath(followReal)) {
            throw RootFsError("blockedDevice", "Writing block devices is prohibited")
        }
        val bytes = decodePayload(data, encoding)
        if (bytes.size > MAX_CHUNK_BYTES) throw RootFsError("payloadTooLarge", "Write exceeds 1 MiB chunk limit")

        val existing = ops.lstat(noFollowReal)
        if (existing != null) {
            when (existing.type) {
                "block" -> throw RootFsError("blockedDevice", "Writing block devices is prohibited")
                "dir" -> throw RootFsError("isDirectory", "Cannot write to a directory")
                "fifo", "socket" -> throw RootFsError("unsupportedFileType", "Unsupported special file")
            }
        }
        val targetStat = if (existing?.type == "symlink") ops.stat(followReal) else existing
        if (targetStat != null) {
            when (targetStat.type) {
                "block" -> throw RootFsError("blockedDevice", "Writing block devices is prohibited")
                "dir" -> throw RootFsError("isDirectory", "Cannot write to a directory")
                "fifo", "socket" -> throw RootFsError("unsupportedFileType", "Unsupported special file")
            }
        }

        val isVirtualKernelPath = isVirtualKernelPath(followReal) || isVirtualKernelPath(noFollowReal)
        val isCharDevice = existing?.type == "char" || targetStat?.type == "char"
        // Atomic temp+rename is safe only for new files or regular files, never char devices or symlinks.
        val useAtomic = atomic && !isVirtualKernelPath && truncate && offset == 0L &&
            (existing == null || existing.type == "file")

        if (useAtomic) {
            val parent = parentOf(noFollowReal)
            if (createParents && parent != null) mkdirRecursive(parent, 0x1ED) // 0755
            val preserveMode = mode ?: (existing?.mode?.and(0xFFF) ?: 0x1A4) // 0644
            val preserveUid = existing?.uid
            val preserveGid = existing?.gid
            val preserveSelinux = if (existing != null) runCatching { ops.getSelinux(noFollowReal) }.getOrNull() else null

            val tmpName = ".dsh-root-write-${UUID.randomUUID()}.tmp"
            val tmpPath = if (parent == null || parent == "/") "/$tmpName" else "$parent/$tmpName"
            var renamed = false
            try {
                // Apply mode and ownership directly on the open FD before closing to prevent symlink TOCTOU.
                ops.openWrite(tmpPath, create = true, exclusive = true, truncate = false, mode = 0x180).use { out ->
                    writeAll(out, bytes)
                    out.fchmod(preserveMode)
                    if (preserveUid != null && preserveGid != null) {
                        runCatching { out.fchown(preserveUid, preserveGid) }
                    }
                    runCatching { out.fsync() }
                }
                if (!preserveSelinux.isNullOrEmpty() && ops.lstat(tmpPath)?.type == "file") {
                    runCatching { ops.setSelinux(tmpPath, preserveSelinux) }
                }
                ops.rename(tmpPath, noFollowReal)
                renamed = true
            } finally {
                if (!renamed) runCatching { ops.remove(tmpPath) }
            }
        } else {
            val writeTarget = if (existing?.type == "symlink") followReal else noFollowReal
            if (createParents && !isVirtualKernelPath && !isCharDevice) {
                parentOf(writeTarget)?.let { mkdirRecursive(it, 0x1ED) }
            }
            val openCreate = !isVirtualKernelPath && !isCharDevice
            val openTruncate = !isVirtualKernelPath && !isCharDevice && truncate && offset == 0L
            val openMode = mode ?: 0x1A4
            ops.openWrite(writeTarget, create = openCreate, exclusive = false, truncate = openTruncate, mode = openMode).use { out ->
                val openedStat = out.fstat()
                when (openedStat.type) {
                    "block" -> throw RootFsError("blockedDevice", "Writing block devices is prohibited")
                    "dir" -> throw RootFsError("isDirectory", "Cannot write to a directory")
                    "fifo", "socket" -> throw RootFsError("unsupportedFileType", "Unsupported special file")
                }
                if (offset > 0L && !out.seek(offset)) {
                    throw RootFsError("invalid", "File does not support seek offset")
                }
                writeAll(out, bytes)
                if (mode != null && !isVirtualKernelPath && openedStat.type != "char") {
                    out.fchmod(mode)
                }
                if (!isVirtualKernelPath && openedStat.type != "char") runCatching { out.fsync() }
            }
        }

        val resolvedTarget = if (existing?.type == "symlink") followReal else noFollowReal
        return linkedMapOf(
            "path" to resolvedTarget,
            "bytesWritten" to bytes.size,
            "atomic" to useAtomic,
        )
    }

    fun mkdir(path: String, recursive: Boolean = false, mode: Int = 0x1ED): Map<String, Any?> {
        val raw = requirePath(path)
        if (mode !in 0..0xFFF) throw RootFsError("invalid", "Invalid mode")
        val realPath = resolveRealPath(raw, followLeaf = false)
        if (isBlockedBlockPath(realPath)) {
            throw RootFsError("blockedDevice", "Blocked device path")
        }
        if (recursive) {
            mkdirRecursive(realPath, mode)
        } else {
            ops.mkdir(realPath, mode)
        }
        return linkedMapOf("path" to realPath, "ok" to true)
    }

    fun delete(path: String, recursive: Boolean = false): Map<String, Any?> {
        val raw = requirePath(path)
        val realPath = resolveRealPath(raw, followLeaf = false)
        if (isProtectedDeletePath(realPath)) {
            throw RootFsError("protectedPath", "Refusing to delete protected mountpoint or root directory")
        }
        if (isBlockedBlockPath(realPath)) {
            throw RootFsError("blockedDevice", "Refusing to delete block device")
        }
        val st = ops.lstat(realPath) ?: throw RootFsError("notFound", "Path not found")
        if (st.type == "block") {
            throw RootFsError("blockedDevice", "Refusing to delete block device")
        }
        if (st.type == "dir" && recursive) {
            deleteRecursive(realPath)
        } else {
            ops.remove(realPath)
        }
        return linkedMapOf("path" to realPath, "ok" to true)
    }

    fun rename(path: String, to: String): Map<String, Any?> {
        val rawSrc = requirePath(path)
        val rawDst = requirePath(to)
        val srcReal = resolveRealPath(rawSrc, followLeaf = false)
        val dstReal = resolveRealPath(rawDst, followLeaf = false)
        if (isProtectedDeletePath(srcReal) || isProtectedDeletePath(dstReal)) {
            throw RootFsError("protectedPath", "Refusing to rename protected root directory")
        }
        if (isBlockedBlockPath(srcReal) || isBlockedBlockPath(dstReal)) {
            throw RootFsError("blockedDevice", "Block device path is not allowed")
        }
        if (ops.lstat(srcReal)?.type == "block" || ops.lstat(dstReal)?.type == "block") {
            throw RootFsError("blockedDevice", "Block device path is not allowed")
        }
        ops.rename(srcReal, dstReal)
        return linkedMapOf("path" to dstReal, "from" to srcReal, "to" to dstReal, "ok" to true)
    }

    fun chmod(path: String, mode: Int): Map<String, Any?> {
        val raw = requirePath(path)
        if (mode !in 0..0xFFF) throw RootFsError("invalid", "Invalid file mode")
        // POSIX chmod follows symlinks, so resolve the full target before checking guards.
        val targetReal = resolveRealPath(raw, followLeaf = true)
        if (isProtectedDeletePath(targetReal)) {
            throw RootFsError("protectedPath", "Refusing to chmod protected root directory")
        }
        if (isBlockedBlockPath(targetReal)) {
            throw RootFsError("blockedDevice", "Block device path is not allowed")
        }
        val st = ops.stat(targetReal) ?: throw RootFsError("notFound", "Path not found")
        if (st.type == "block") {
            throw RootFsError("blockedDevice", "Block device path is not allowed")
        }
        ops.chmod(targetReal, mode)
        return linkedMapOf("path" to targetReal, "mode" to formatOctalMode(mode), "ok" to true)
    }

    /**
     * Resolves symlinks and `..` in POSIX left-to-right order via [ops.lstat] and [ops.readlink],
     * expanding any directory symlink before applying a following `..` component.
     */
    internal fun resolveRealPath(rawPath: String, followLeaf: Boolean): String {
        if (rawPath == "/") return "/"
        val effectiveFollowLeaf = followLeaf || (rawPath.length > 1 && rawPath.endsWith('/'))
        val pending = ArrayDeque(rawPath.split('/').filter { it.isNotEmpty() })
        val resolved = ArrayList<String>()
        var links = 0
        while (pending.isNotEmpty()) {
            val seg = pending.removeFirst()
            when (seg) {
                "", "." -> continue
                ".." -> {
                    if (resolved.isNotEmpty()) {
                        val prev = "/" + resolved.joinToString("/")
                        val prevStat = ops.lstat(prev) ?: throw RootFsError("notFound", "Path not found")
                        if (prevStat.type != "dir") throw RootFsError("notDirectory", "Path component is not a directory")
                        resolved.removeAt(resolved.size - 1)
                    }
                    continue
                }
            }
            resolved += seg
            val isLeaf = pending.isEmpty()
            if (isLeaf && !effectiveFollowLeaf) continue
            val current = "/" + resolved.joinToString("/")
            val st = ops.lstat(current) ?: continue
            if (st.type == "symlink") {
                if (++links > MAX_SYMLINK_DEPTH) {
                    throw RootFsError("ioError", "Too many levels of symbolic links")
                }
                val target = ops.readlink(current) ?: continue
                resolved.removeAt(resolved.size - 1)
                if (target.startsWith('/')) resolved.clear()
                val targetSegs = target.split('/').filter { it.isNotEmpty() }
                for (i in targetSegs.size - 1 downTo 0) {
                    pending.addFirst(targetSegs[i])
                }
            }
        }
        return if (resolved.isEmpty()) "/" else "/" + resolved.joinToString("/")
    }

    private fun mkdirRecursive(path: String, mode: Int) {
        val parts = path.split('/').filter { it.isNotEmpty() }
        val current = StringBuilder()
        for (part in parts) {
            current.append('/').append(part)
            val candidate = current.toString()
            val st = ops.stat(candidate)
            if (st == null) {
                ops.mkdir(candidate, mode)
            } else if (st.type != "dir") {
                throw RootFsError("notDirectory", "Parent path is not a directory")
            }
        }
    }

    private fun deleteRecursive(dir: String) {
        // Explicit stack avoids deep recursion; lstat ensures symlinks are unlinked, never followed.
        val stack = ArrayDeque<Pair<String, Boolean>>()
        stack.addLast(dir to false)
        while (stack.isNotEmpty()) {
            val (current, visited) = stack.removeLast()
            if (isProtectedDeletePath(current)) {
                throw RootFsError("protectedPath", "Refusing to delete protected mountpoint or root directory")
            }
            if (visited) {
                ops.remove(current)
                continue
            }
            // Re-verify with lstat right before listing so a concurrent directory->symlink swap is never followed.
            val dirStat = ops.lstat(current) ?: continue
            if (dirStat.type == "block") throw RootFsError("blockedDevice", "Refusing to delete block device")
            if (dirStat.type != "dir") {
                ops.remove(current)
                continue
            }
            stack.addLast(current to true)
            val prefix = if (current == "/") "/" else "$current/"
            for (name in ops.listNames(current)) {
                val child = prefix + name
                val st = ops.lstat(child) ?: continue
                if (st.type == "block") throw RootFsError("blockedDevice", "Refusing to delete block device")
                if (st.type == "dir") {
                    stack.addLast(child to false)
                } else {
                    ops.remove(child)
                }
            }
        }
    }

    private fun writeAll(out: RootFsOps.OpenFile, bytes: ByteArray) {
        var off = 0
        while (off < bytes.size) {
            val n = out.write(bytes, off, bytes.size - off)
            if (n <= 0) throw RootFsError("ioError", "Short write")
            off += n
        }
    }

    companion object {
        const val MAX_PATH_LENGTH = 4096
        const val MAX_SYMLINK_DEPTH = 40
        const val DEFAULT_LIST_LIMIT = 500
        const val MAX_LIST_LIMIT = 1000
        const val DEFAULT_READ_BYTES = 256 * 1024
        const val MAX_CHUNK_BYTES = 1024 * 1024

        private val PROTECTED_DELETE_PATHS = setOf(
            "/", "/system", "/system_ext", "/vendor", "/product", "/odm",
            "/apex", "/data", "/proc", "/sys", "/dev", "/mnt",
            "/storage", "/sdcard", "/etc", "/bin", "/sbin",
        )

        /** Validates an absolute POSIX path while preserving `..` components for symlink-aware resolution. */
        fun requirePath(raw: String): String {
            if (raw.isEmpty() || raw.length > MAX_PATH_LENGTH || !raw.startsWith('/') || '\u0000' in raw) {
                throw RootFsError("invalid", "Invalid absolute path")
            }
            val trailingSlash = raw.length > 1 && raw.endsWith('/')
            val parts = raw.split('/').filter { it.isNotEmpty() && it != "." }
            return when {
                parts.isEmpty() -> "/"
                trailingSlash -> "/" + parts.joinToString("/") + "/"
                else -> "/" + parts.joinToString("/")
            }
        }

        fun normalizePath(raw: String): String {
            val parts = ArrayList<String>()
            for (seg in raw.split('/')) {
                when (seg) {
                    "", "." -> continue
                    ".." -> if (parts.isNotEmpty()) parts.removeAt(parts.size - 1)
                    else -> parts += seg
                }
            }
            return if (parts.isEmpty()) "/" else "/" + parts.joinToString("/")
        }

        fun isProtectedDeletePath(normalized: String): Boolean = normalized in PROTECTED_DELETE_PATHS

        fun isBlockedBlockPath(normalized: String): Boolean =
            normalized == "/dev/block" || normalized.startsWith("/dev/block/")

        fun isVirtualKernelPath(normalized: String): Boolean =
            normalized == "/sys" || normalized.startsWith("/sys/") ||
                normalized == "/proc" || normalized.startsWith("/proc/")

        fun parseMode(raw: Any?): Int? = when (raw) {
            null -> null
            is Int -> raw.takeIf { it in 0..0xFFF }
            is Long -> raw.takeIf { it in 0L..0xFFFL }?.toInt()
            is String -> {
                val trimmed = raw.trim().removePrefix("0o").removePrefix("0O")
                if (trimmed.matches(Regex("[0-7]{3,4}"))) trimmed.toInt(8).takeIf { it in 0..0xFFF } else null
            }
            else -> null
        }

        fun formatOctalMode(mode: Int): String = String.format(Locale.ROOT, "%04o", mode and 0xFFF)

        private fun parentOf(normalized: String): String? {
            if (normalized == "/") return null
            val idx = normalized.lastIndexOf('/')
            return if (idx <= 0) "/" else normalized.substring(0, idx)
        }

        private fun encodePayload(raw: ByteArray, requested: String): Triple<String, Boolean, String> {
            return when (requested) {
                "base64" -> Triple("base64", looksBinary(raw), Base64.getEncoder().encodeToString(raw))
                "utf8" -> {
                    val binary = looksBinary(raw)
                    Triple("utf8", binary, String(raw, Charsets.UTF_8))
                }
                else -> {
                    if (raw.any { it == 0.toByte() }) {
                        Triple("base64", true, Base64.getEncoder().encodeToString(raw))
                    } else {
                        val decoded = try {
                            Charsets.UTF_8.newDecoder()
                                .onMalformedInput(CodingErrorAction.REPORT)
                                .onUnmappableCharacter(CodingErrorAction.REPORT)
                                .decode(ByteBuffer.wrap(raw))
                                .toString()
                        } catch (_: Exception) {
                            null
                        }
                        if (decoded != null) Triple("utf8", false, decoded)
                        else Triple("base64", true, Base64.getEncoder().encodeToString(raw))
                    }
                }
            }
        }

        private fun looksBinary(raw: ByteArray): Boolean {
            if (raw.any { it == 0.toByte() }) return true
            return try {
                Charsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(raw))
                false
            } catch (_: Exception) {
                true
            }
        }

        private fun decodePayload(data: String, encoding: String): ByteArray = when (encoding) {
            "utf8" -> data.toByteArray(Charsets.UTF_8)
            "base64" -> try {
                Base64.getDecoder().decode(data)
            } catch (_: IllegalArgumentException) {
                throw RootFsError("invalid", "Invalid base64 payload")
            }
            else -> throw RootFsError("invalid", "Unsupported write encoding")
        }
    }
}

internal object AndroidOsRootFsOps : RootFsOps {
    override fun lstat(path: String): RootFsOps.Stat? = try {
        toStat(Os.lstat(path))
    } catch (e: ErrnoException) {
        if (e.errno == OsConstants.ENOENT || e.errno == OsConstants.ENOTDIR) null else throw mapErrno(e)
    }

    override fun stat(path: String): RootFsOps.Stat? = try {
        toStat(Os.stat(path))
    } catch (e: ErrnoException) {
        if (e.errno == OsConstants.ENOENT || e.errno == OsConstants.ENOTDIR) null else throw mapErrno(e)
    }

    override fun readlink(path: String): String? = try {
        Os.readlink(path)
    } catch (_: ErrnoException) {
        null
    }

    override fun getSelinux(path: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        return try {
            val raw = Os.getxattr(path, "security.selinux") ?: return null
            val end = raw.indexOf(0.toByte()).let { if (it < 0) raw.size else it }
            String(raw, 0, end, Charsets.UTF_8)
        } catch (_: Throwable) {
            null
        }
    }

    override fun setSelinux(path: String, context: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val bytes = context.toByteArray(Charsets.UTF_8) + byteArrayOf(0)
            Os.setxattr(path, "security.selinux", bytes, 0)
        } catch (_: Throwable) {
            // SELinux xattr preservation is best-effort across filesystems (e.g. FUSE/vfat).
        }
    }

    override fun listNames(path: String): List<String> {
        val list = File(path).list() ?: throw RootFsError("ioError", "Unable to read directory")
        return list.asList()
    }

    override fun openRead(path: String): RootFsOps.OpenFile = try {
        // O_NONBLOCK prevents FIFOs (or symlinks to FIFOs) from hanging the single-threaded host.
        AndroidOpenFile(Os.open(path, OsConstants.O_RDONLY or OsConstants.O_CLOEXEC or OsConstants.O_NONBLOCK, 0))
    } catch (e: ErrnoException) {
        throw mapErrno(e)
    }

    override fun openWrite(path: String, create: Boolean, exclusive: Boolean, truncate: Boolean, mode: Int): RootFsOps.OpenFile {
        var flags = OsConstants.O_WRONLY or OsConstants.O_CLOEXEC or OsConstants.O_NONBLOCK
        if (create) flags = flags or OsConstants.O_CREAT
        if (exclusive) flags = flags or OsConstants.O_EXCL
        if (truncate) flags = flags or OsConstants.O_TRUNC
        return try {
            AndroidOpenFile(Os.open(path, flags, mode))
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    override fun mkdir(path: String, mode: Int) {
        try {
            Os.mkdir(path, mode)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    override fun chmod(path: String, mode: Int) {
        try {
            Os.chmod(path, mode)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    override fun chown(path: String, uid: Int, gid: Int) {
        try {
            Os.chown(path, uid, gid)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    override fun rename(from: String, to: String) {
        try {
            Os.rename(from, to)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    override fun remove(path: String) {
        try {
            Os.remove(path)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }
    }

    private class AndroidOpenFile(private val fd: FileDescriptor) : RootFsOps.OpenFile {
        private var closed = false

        override fun fstat(): RootFsOps.Stat = try {
            toStat(Os.fstat(fd))
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }

        override fun seek(offset: Long): Boolean = try {
            Os.lseek(fd, offset, OsConstants.SEEK_SET)
            true
        } catch (e: ErrnoException) {
            if (e.errno == OsConstants.ESPIPE || e.errno == OsConstants.EINVAL) false else throw mapErrno(e)
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int = try {
            Os.read(fd, buffer, offset, length)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }

        override fun write(buffer: ByteArray, offset: Int, length: Int): Int = try {
            Os.write(fd, buffer, offset, length)
        } catch (e: ErrnoException) {
            throw mapErrno(e)
        }

        override fun fchmod(mode: Int) {
            try {
                Os.fchmod(fd, mode)
            } catch (e: ErrnoException) {
                throw mapErrno(e)
            }
        }

        override fun fchown(uid: Int, gid: Int) {
            try {
                Os.fchown(fd, uid, gid)
            } catch (e: ErrnoException) {
                throw mapErrno(e)
            }
        }

        override fun fsync() {
            try {
                Os.fsync(fd)
            } catch (e: ErrnoException) {
                throw mapErrno(e)
            }
        }

        override fun close() {
            if (closed) return
            closed = true
            runCatching { Os.close(fd) }
        }
    }

    private fun toStat(st: StructStat): RootFsOps.Stat {
        val m = st.st_mode
        val type = when {
            OsConstants.S_ISREG(m) -> "file"
            OsConstants.S_ISDIR(m) -> "dir"
            OsConstants.S_ISLNK(m) -> "symlink"
            OsConstants.S_ISCHR(m) -> "char"
            OsConstants.S_ISBLK(m) -> "block"
            OsConstants.S_ISFIFO(m) -> "fifo"
            OsConstants.S_ISSOCK(m) -> "socket"
            else -> "other"
        }
        val mtimeMs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            st.st_mtim.tv_sec * 1000L + st.st_mtim.tv_nsec / 1_000_000L
        } else {
            st.st_mtime * 1000L
        }
        return RootFsOps.Stat(
            type = type,
            size = st.st_size,
            mode = m and 0xFFF,
            uid = st.st_uid,
            gid = st.st_gid,
            mtimeMs = mtimeMs,
        )
    }

    private fun mapErrno(e: ErrnoException): RootFsError = when (e.errno) {
        OsConstants.ENOENT -> RootFsError("notFound", "Path not found")
        OsConstants.EACCES, OsConstants.EPERM -> RootFsError("permissionDenied", "Permission denied")
        OsConstants.EISDIR -> RootFsError("isDirectory", "Path is a directory")
        OsConstants.ENOTDIR -> RootFsError("notDirectory", "Not a directory")
        OsConstants.EEXIST -> RootFsError("alreadyExists", "Path already exists")
        OsConstants.ENOTEMPTY -> RootFsError("notEmpty", "Directory is not empty")
        OsConstants.ENOSPC -> RootFsError("noSpace", "No space left on device")
        OsConstants.EROFS -> RootFsError("readOnlyFs", "Read-only file system")
        OsConstants.ENXIO -> RootFsError("unsupportedFileType", "Unsupported special file")
        OsConstants.EINVAL -> RootFsError("invalid", "Invalid argument")
        else -> RootFsError("ioError", "I/O error (${e.errno})")
    }
}
