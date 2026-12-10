package io.github.ccch1mneyyy.dsh_app.files.saf

import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.Paths

/** Pins every guest ancestor before using a single child name. No guest path is reopened bare. */
class OsSafPosix(rootfs: File) : SafPosix {
    private val paths = SafHostPaths(rootfs)
    private val pinFlags = SafLinuxFlags.O_PATH or OsConstants.O_NOFOLLOW or SafLinuxFlags.O_CLOEXEC

    override fun lstat(file: File): SafStat? = try {
        withParent(file, SafHostAccess.METADATA) { parent, name -> Os.lstat(child(parent, name)).toSafStat() }
    } catch (error: ErrnoException) {
        if (error.errno == OsConstants.ENOENT || error.errno == OsConstants.ENOTDIR) null else throw error.ioError()
    }

    override fun readlink(file: File): String = io {
        withParent(file, SafHostAccess.METADATA) { parent, name -> Os.readlink(child(parent, name)) }
    }

    override fun list(directory: File): List<String> = io {
        val plan = paths.plan(directory, SafHostAccess.LIST)
        pinDirectory(plan.segments).use { pinned ->
            Files.newDirectoryStream(Paths.get(proc(pinned))).use { entries -> entries.map { it.fileName.toString() } }
        }
    }

    override fun chmod(file: File, mode: Int) = io {
        withParent(file, SafHostAccess.WRITE) { parent, name ->
            openOwned(child(parent, name), pinFlags).use { pinned ->
                val kind = Os.fstat(pinned.fileDescriptor).toSafStat().kind
                if (kind != SafNodeKind.REGULAR && kind != SafNodeKind.DIRECTORY) {
                    throw FileNotFoundException("Cannot change permissions on this node")
                }
                // fchmod rejects O_PATH. This magic link names the pinned inode, not a guest symlink.
                Os.chmod(proc(pinned), mode and 0xfff)
            }
        }
    }

    override fun unlink(file: File) = removeName(file)
    override fun rmdir(directory: File) = removeName(directory)

    private fun removeName(file: File) = io {
        paths.requireMutableName(file)
        withParent(file, SafHostAccess.WRITE) { parent, name -> Os.remove(child(parent, name)) }
    }

    override fun mkdir(directory: File, mode: Int) = io {
        withParent(directory, SafHostAccess.WRITE) { parent, name ->
            val path = child(parent, name)
            Os.mkdir(path, mode and 0xfff)
            openOwned(path, pinFlags).use { pinned ->
                if (Os.fstat(pinned.fileDescriptor).toSafStat().kind != SafNodeKind.DIRECTORY) {
                    throw FileNotFoundException("Created directory changed")
                }
                Os.chmod(proc(pinned), mode and 0xfff)
            }
        }
    }

    override fun rename(source: File, target: File, replace: Boolean) = io {
        paths.requireMutableName(source)
        paths.requireMutableName(target)
        withParent(source, SafHostAccess.WRITE) { sourceParent, sourceName ->
            withParent(target, SafHostAccess.WRITE) { targetParent, targetName ->
                val from = child(sourceParent, sourceName)
                val to = child(targetParent, targetName)
                if (!replace && statOrNull(to) != null) throw FileAlreadyExistsException(target.name)
                // API 26 has no public renameat2; an external creator can still race this check.
                Os.rename(from, to)
            }
        }
    }

    override fun createFile(file: File, mode: Int) = io {
        withParent(file, SafHostAccess.WRITE) { parent, name ->
            val fd = Os.open(child(parent, name), OsConstants.O_WRONLY or OsConstants.O_CREAT or
                OsConstants.O_EXCL or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or SafLinuxFlags.O_CLOEXEC, mode and 0xfff)
            try { Os.fchmod(fd, mode and 0xfff) } finally { Os.close(fd) }
        }
    }

    /** Does not truncate. The caller checks its live grant and inode before requesting truncation. */
    fun openRegular(file: File, access: SafOpenMode, expected: SafStat? = null): SafDescriptor = io {
        val plan = paths.plan(file, if (access.writable) SafHostAccess.WRITE else SafHostAccess.READ)
        var result: SafDescriptor? = null
        try {
            pinDirectory(plan.segments.dropLast(1)).use { parent ->
                openOwned(child(parent, plan.segments.last()), pinFlags).use { pinned ->
                    val stat = Os.fstat(pinned.fileDescriptor).toSafStat()
                    if (stat.kind != SafNodeKind.REGULAR) throw FileNotFoundException("Document is not a regular file")
                    if (expected != null && !stat.sameNode(expected)) throw SecurityException("Document changed while opening")
                    val readWrite = access == SafOpenMode.READ_WRITE || access == SafOpenMode.READ_WRITE_TRUNCATE
                    val flags = (if (readWrite) OsConstants.O_RDWR else if (access.writable) OsConstants.O_WRONLY else OsConstants.O_RDONLY) or
                        OsConstants.O_NONBLOCK or SafLinuxFlags.O_CLOEXEC or (if (access.append) OsConstants.O_APPEND else 0)
                    // Only this kernel-owned magic link is followed, after O_PATH fstat ruled out special nodes.
                    val opened = openOwned(proc(pinned), flags)
                    var reader: ParcelFileDescriptor? = null
                    try {
                        if (!Os.fstat(opened.fileDescriptor).toSafStat().sameNode(stat)) throw SecurityException("Opened inode changed")
                        if (access.writable && !readWrite) {
                            reader = try { openOwned(proc(pinned), OsConstants.O_RDONLY or OsConstants.O_NONBLOCK or SafLinuxFlags.O_CLOEXEC) }
                            catch (error: ErrnoException) {
                                if (error.errno == OsConstants.EACCES || error.errno == OsConstants.EPERM) null else throw error
                            }
                        }
                        SafDescriptor(opened, reader, !access.writable || readWrite, access.writable, access.append).also { result = it }
                    } catch (error: Throwable) {
                        runCatching { reader?.close() }
                        runCatching { opened.close() }
                        throw error
                    }
                }
            }
        } catch (error: Throwable) {
            runCatching { result?.close() }
            throw error
        }
    }

    override fun input(file: File): InputStream {
        val handle = openRegular(file, SafOpenMode.READ)
        return object : InputStream() {
            private var position = 0L
            override fun read(): Int {
                val single = ByteArray(1)
                return if (read(single) < 0) -1 else single[0].toInt() and 0xff
            }
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                require(offset >= 0 && length >= 0 && offset <= bytes.size - length)
                if (length == 0) return 0
                val buffer = if (offset == 0) bytes else ByteArray(length)
                val count = handle.readAt(position, buffer, length)
                if (count == 0) return -1
                if (offset != 0) buffer.copyInto(bytes, offset, 0, count)
                position += count
                return count
            }
            override fun close() = handle.close()
        }
    }

    override fun output(file: File, append: Boolean): OutputStream {
        val handle = openRegular(file, if (append) SafOpenMode.APPEND else SafOpenMode.WRITE)
        try { if (!append) handle.truncate(0) } catch (error: Throwable) { runCatching { handle.close() }; throw error }
        return object : OutputStream() {
            private var position = 0L
            override fun write(value: Int) = write(byteArrayOf(value.toByte()))
            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                require(offset >= 0 && length >= 0 && offset <= bytes.size - length)
                var done = 0
                while (done < length) {
                    val start = offset + done
                    val buffer = if (start == 0) bytes else bytes.copyOfRange(start, offset + length)
                    val count = if (append) handle.append(buffer, length - done) else handle.writeAt(position, buffer, length - done)
                    if (count <= 0) throw IOException("No progress while writing document")
                    done += count
                    position += count
                }
            }
            override fun flush() = handle.flush()
            override fun close() = handle.close()
        }
    }

    private inline fun <T> withParent(file: File, access: SafHostAccess, block: (ParcelFileDescriptor, String) -> T): T {
        val plan = paths.plan(file, access)
        return pinDirectory(plan.segments.dropLast(1)).use { block(it, plan.segments.last()) }
    }

    private fun pinDirectory(parts: List<String>): ParcelFileDescriptor {
        var current = openOwned(paths.base.path, pinFlags)
        try {
            requireDirectory(current)
            for (part in parts) {
                val next = openOwned(child(current, part), pinFlags)
                try { requireDirectory(next) } catch (error: Throwable) { runCatching { next.close() }; throw error }
                val previous = current
                current = next
                previous.close()
            }
            return current
        } catch (error: Throwable) {
            runCatching { current.close() }
            throw error
        }
    }

    private fun requireDirectory(descriptor: ParcelFileDescriptor) {
        if (Os.fstat(descriptor.fileDescriptor).toSafStat().kind != SafNodeKind.DIRECTORY) {
            throw SecurityException("Ancestor is not a real directory")
        }
    }

    private fun openOwned(path: String, flags: Int): ParcelFileDescriptor {
        val fd = Os.open(path, flags, 0)
        try { return ParcelFileDescriptor.dup(fd) } finally { runCatching { Os.close(fd) } }
    }

    private fun statOrNull(path: String): SafStat? = try { Os.lstat(path).toSafStat() }
    catch (error: ErrnoException) { if (error.errno == OsConstants.ENOENT) null else throw error }

    private fun proc(descriptor: ParcelFileDescriptor) = "/proc/self/fd/${descriptor.fd}"
    private fun child(parent: ParcelFileDescriptor, name: String) = "${proc(parent)}/$name"
    private inline fun <T> io(block: () -> T): T = try { block() } catch (error: ErrnoException) { throw error.ioError() }
}

private fun StructStat.toSafStat() = SafStat(st_mode, st_size, st_mtime * 1000, st_dev, st_ino)

private fun ErrnoException.ioError(): IOException = when (errno) {
    OsConstants.ENOENT, OsConstants.ENOTDIR, OsConstants.ELOOP -> FileNotFoundException("Document unavailable")
    OsConstants.EEXIST -> FileAlreadyExistsException("Document already exists")
    else -> IOException("Document I/O failed (errno $errno)")
}.apply { initCause(this@ioError) }

/** An ordinary inode opened behind a validated O_PATH handle. */
class SafDescriptor internal constructor(
    private val descriptor: ParcelFileDescriptor,
    private val reader: ParcelFileDescriptor?,
    private val readable: Boolean,
    private val writable: Boolean,
    private val appendMode: Boolean,
) : SafFileHandle {
    private var closed = false
    override val canReadPrefix: Boolean get() = readable || reader != null

    @Synchronized override fun stat(): SafStat = use { Os.fstat(descriptor.fileDescriptor).toSafStat() }

    @Synchronized override fun readAt(offset: Long, data: ByteArray, size: Int): Int = use {
        if (!readable) throw IOException("Document was not opened for reading")
        require(offset >= 0 && size in 0..data.size)
        Os.pread(descriptor.fileDescriptor, data, 0, size, offset)
    }

    @Synchronized override fun prefix(size: Int): ByteArray = use {
        require(size >= 0)
        val input = reader ?: if (readable) descriptor else return@use byteArrayOf()
        val buffer = ByteArray(size)
        var count = 0
        while (count < size) {
            val read = Os.pread(input.fileDescriptor, buffer, count, size - count, count.toLong())
            if (read <= 0) break
            count += read
        }
        buffer.copyOf(count)
    }

    @Synchronized override fun writeAt(offset: Long, data: ByteArray, size: Int): Int = use {
        if (!writable) throw IOException("Document is read only")
        require(offset >= 0 && size in 0..data.size)
        Os.pwrite(descriptor.fileDescriptor, data, 0, size, offset)
    }

    @Synchronized override fun append(data: ByteArray, size: Int): Int = use {
        if (!writable || !appendMode) throw IOException("Document was not opened for append")
        require(size in 0..data.size)
        Os.write(descriptor.fileDescriptor, data, 0, size)
    }

    @Synchronized override fun truncate(size: Long) = use {
        if (!writable) throw IOException("Document is read only")
        require(size >= 0)
        Os.ftruncate(descriptor.fileDescriptor, size)
    }

    @Synchronized override fun flush() = use { Os.fsync(descriptor.fileDescriptor) }

    @Synchronized override fun chmod(mode: Int) = use {
        if (!writable) throw IOException("Document is read only")
        Os.fchmod(descriptor.fileDescriptor, mode and 0xfff)
    }

    @Synchronized override fun close() {
        if (closed) return
        closed = true
        try { reader?.close() } finally { descriptor.close() }
    }

    private inline fun <T> use(block: () -> T): T {
        if (closed) throw IOException("Document is closed")
        return try { block() } catch (error: ErrnoException) { throw error.ioError() }
    }
}
