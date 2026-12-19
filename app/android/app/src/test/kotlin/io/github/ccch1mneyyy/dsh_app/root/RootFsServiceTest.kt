package io.github.ccch1mneyyy.dsh_app.root

import android.content.ContextWrapper
import io.github.ccch1mneyyy.dsh_app.phone.shell.ShellJobCore
import io.github.ccch1mneyyy.dsh_app.phone.shell.ShellOwnedProcess
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

class RootFsServiceTest {
    private class FakeFsOps : RootFsOps {
        class Entry(
            var type: String = "file",
            var content: ByteArray = ByteArray(0),
            var mode: Int = 0x1A4,
            var uid: Int = 0,
            var gid: Int = 0,
            var mtimeMs: Long = 1_700_000_000_000L,
            var linkTarget: String? = null,
            var selinux: String? = null,
            var reportedSize: Long? = null,
            var seekable: Boolean = true,
        )

        val entries = linkedMapOf<String, Entry>("/" to Entry(type = "dir", mode = 0x1ED))
        val renames = mutableListOf<Pair<String, String>>()
        val openWrites = mutableListOf<String>()
        val pathChmodCalls = mutableListOf<String>()
        val pathChownCalls = mutableListOf<String>()
        val fchmodCalls = mutableListOf<Int>()
        val fchownCalls = mutableListOf<Pair<Int, Int>>()

        fun putFile(
            path: String,
            bytes: ByteArray,
            mode: Int = 0x1A4,
            uid: Int = 0,
            gid: Int = 0,
            selinux: String? = null,
            reportedSize: Long? = null,
            seekable: Boolean = true,
        ) {
            ensureParents(path)
            entries[path] = Entry("file", bytes.copyOf(), mode, uid, gid, selinux = selinux, reportedSize = reportedSize, seekable = seekable)
        }

        fun putDir(path: String) {
            ensureParents(path)
            entries.putIfAbsent(path, Entry(type = "dir", mode = 0x1ED))
        }

        fun putSymlink(path: String, target: String) {
            ensureParents(path)
            entries[path] = Entry(type = "symlink", linkTarget = target, mode = 0x1FF)
        }

        fun putBlock(path: String) {
            ensureParents(path)
            entries[path] = Entry(type = "block", mode = 0x180)
        }

        fun putChar(path: String) {
            ensureParents(path)
            entries[path] = Entry(type = "char", mode = 0x1B6)
        }

        fun putFifo(path: String) {
            ensureParents(path)
            entries[path] = Entry(type = "fifo", mode = 0x180)
        }

        fun putSocket(path: String) {
            ensureParents(path)
            entries[path] = Entry(type = "socket", mode = 0x180)
        }

        private fun ensureParents(path: String) {
            val parts = path.split('/').filter { it.isNotEmpty() }.dropLast(1)
            val sb = StringBuilder()
            for (p in parts) {
                sb.append('/').append(p)
                entries.putIfAbsent(sb.toString(), Entry(type = "dir", mode = 0x1ED))
            }
        }

        private fun toStat(e: Entry) = RootFsOps.Stat(
            type = e.type,
            size = e.reportedSize ?: e.content.size.toLong(),
            mode = e.mode,
            uid = e.uid,
            gid = e.gid,
            mtimeMs = e.mtimeMs,
        )

        override fun lstat(path: String): RootFsOps.Stat? = entries[path]?.let(::toStat)

        override fun stat(path: String): RootFsOps.Stat? {
            var cur = path
            repeat(8) {
                val e = entries[cur] ?: return null
                if (e.type != "symlink") return toStat(e)
                cur = e.linkTarget ?: return null
            }
            return null
        }

        override fun readlink(path: String): String? = entries[path]?.takeIf { it.type == "symlink" }?.linkTarget
        override fun getSelinux(path: String): String? = entries[path]?.selinux
        override fun setSelinux(path: String, context: String) {
            entries[path]?.selinux = context
        }

        override fun listNames(path: String): List<String> {
            val prefix = if (path == "/") "/" else "$path/"
            return entries.keys
                .filter { it.startsWith(prefix) && it != path }
                .map { it.removePrefix(prefix) }
                .filter { '/' !in it }
        }

        override fun openRead(path: String): RootFsOps.OpenFile {
            val e = entries[path] ?: throw RootFsError("notFound", "Not found")
            var pos = 0
            return object : RootFsOps.OpenFile {
                override fun fstat(): RootFsOps.Stat = toStat(e)
                override fun seek(offset: Long): Boolean {
                    if (!e.seekable) return false
                    pos = offset.toInt().coerceAtLeast(0)
                    return true
                }
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    if (pos >= e.content.size) return 0
                    val n = minOf(length, e.content.size - pos)
                    System.arraycopy(e.content, pos, buffer, offset, n)
                    pos += n
                    return n
                }
                override fun write(buffer: ByteArray, offset: Int, length: Int): Int = throw UnsupportedOperationException()
                override fun fchmod(mode: Int) = throw UnsupportedOperationException()
                override fun fchown(uid: Int, gid: Int) = throw UnsupportedOperationException()
                override fun fsync() = Unit
                override fun close() = Unit
            }
        }

        override fun openWrite(path: String, create: Boolean, exclusive: Boolean, truncate: Boolean, mode: Int): RootFsOps.OpenFile {
            openWrites += "$path|create=$create|excl=$exclusive|trunc=$truncate"
            val existing = entries[path]
            if (exclusive && existing != null) throw RootFsError("alreadyExists", "Exists")
            if (!create && existing == null) throw RootFsError("notFound", "Not found")
            val entry = existing ?: Entry(type = "file", mode = mode).also { entries[path] = it }
            if (truncate) entry.content = ByteArray(0)
            val buf = ByteArrayOutputStream().apply { write(entry.content) }
            var pos = 0
            return object : RootFsOps.OpenFile {
                override fun fstat(): RootFsOps.Stat = toStat(entry)
                override fun seek(offset: Long): Boolean {
                    pos = offset.toInt()
                    return true
                }
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int = throw UnsupportedOperationException()
                override fun write(buffer: ByteArray, offset: Int, length: Int): Int {
                    val cur = buf.toByteArray()
                    val end = pos + length
                    val next = if (end > cur.size) cur.copyOf(end) else cur
                    System.arraycopy(buffer, offset, next, pos, length)
                    buf.reset()
                    buf.write(next)
                    pos = end
                    return length
                }
                override fun fchmod(mode: Int) {
                    fchmodCalls += mode
                    entry.mode = mode
                }
                override fun fchown(uid: Int, gid: Int) {
                    fchownCalls += uid to gid
                    entry.uid = uid
                    entry.gid = gid
                }
                override fun fsync() = Unit
                override fun close() {
                    entry.content = buf.toByteArray()
                }
            }
        }

        override fun mkdir(path: String, mode: Int) {
            if (path in entries) throw RootFsError("alreadyExists", "Exists")
            entries[path] = Entry(type = "dir", mode = mode)
        }

        override fun chmod(path: String, mode: Int) {
            pathChmodCalls += path
            val e = entries[path] ?: throw RootFsError("notFound", "Not found")
            e.mode = mode
        }

        override fun chown(path: String, uid: Int, gid: Int) {
            pathChownCalls += path
            val e = entries[path] ?: throw RootFsError("notFound", "Not found")
            e.uid = uid
            e.gid = gid
        }

        override fun rename(from: String, to: String) {
            val e = entries.remove(from) ?: throw RootFsError("notFound", "Not found")
            entries[to] = e
            renames += from to to
        }

        override fun remove(path: String) {
            val e = entries[path] ?: throw RootFsError("notFound", "Not found")
            if (e.type == "dir" && listNames(path).isNotEmpty()) throw RootFsError("notEmpty", "Not empty")
            entries.remove(path)
        }
    }

    private fun expectCode(code: String, block: () -> Unit) {
        try {
            block()
            fail("Expected RootFsError($code)")
        } catch (e: RootFsError) {
            assertEquals(code, e.code)
        }
    }

    @Test fun readsProcVirtualFileWithZeroStSizeSequentiallyAndDetectsBinary() {
        val fake = FakeFsOps()
        fake.putFile("/proc/cpuinfo", "processor : 0\nHardware : Test\n".toByteArray(), reportedSize = 0L, seekable = false)
        fake.putFile("/data/local/tmp/bin.dat", byteArrayOf(0x7f, 0x45, 0x4c, 0x46, 0x00, 0xff.toByte()))
        val fs = RootFsService(fake)

        val proc = fs.read("/proc/cpuinfo", offset = 0, maxBytes = 1024, encoding = "auto")
        assertEquals("utf8", proc["encoding"])
        assertEquals(false, proc["isBinary"])
        assertEquals(true, proc["eof"])
        assertEquals("processor : 0\nHardware : Test\n", proc["data"])

        // Offset on non-seekable /proc falls back to sequential skip.
        val sliced = fs.read("/proc/cpuinfo", offset = 14, maxBytes = 8, encoding = "auto")
        assertEquals("Hardware", sliced["data"])
        assertEquals(false, sliced["eof"])
        assertEquals(22L, sliced["nextOffset"])

        // Binary auto detection returns base64 + isBinary = true.
        val bin = fs.read("/data/local/tmp/bin.dat", encoding = "auto")
        assertEquals("base64", bin["encoding"])
        assertEquals(true, bin["isBinary"])
        assertArrayEquals(
            byteArrayOf(0x7f, 0x45, 0x4c, 0x46, 0x00, 0xff.toByte()),
            Base64.getDecoder().decode(bin["data"] as String),
        )
    }

    @Test fun atomicWritePreservesMetadataAndSysProcUsesDirectWriteAndBlocksDevBlock() {
        val fake = FakeFsOps()
        fake.putFile("/data/local/tmp/conf", "old".toByteArray(), mode = 0x180, uid = 1000, gid = 2000, selinux = "u:object_r:system_data_file:s0")
        fake.putFile("/sys/class/leds/test/brightness", "0".toByteArray(), reportedSize = 0L)
        fake.putBlock("/dev/block/sda1")
        val fs = RootFsService(fake)

        val atomicRes = fs.write("/data/local/tmp/conf", "updated", encoding = "utf8")
        assertEquals(true, atomicRes["atomic"])
        assertEquals(7, atomicRes["bytesWritten"])
        assertEquals(1, fake.renames.size)
        // Atomic write must apply mode & ownership on the open FD before close (never path chmod/chown).
        assertTrue(fake.pathChmodCalls.isEmpty())
        assertTrue(fake.pathChownCalls.isEmpty())
        assertEquals(listOf(0x180), fake.fchmodCalls)
        assertEquals(listOf(1000 to 2000), fake.fchownCalls)
        val stat = fs.stat("/data/local/tmp/conf")
        assertEquals("0600", stat["mode"])
        assertEquals(1000, stat["uid"])
        assertEquals(2000, stat["gid"])
        assertEquals("u:object_r:system_data_file:s0", stat["selinux"])

        // /sys write must NOT use atomic temp + rename and must NOT pass O_CREAT or O_TRUNC.
        val sysRes = fs.write("/sys/class/leds/test/brightness", "255", encoding = "utf8")
        assertEquals(false, sysRes["atomic"])
        assertEquals(1, fake.renames.size)
        assertTrue(fake.openWrites.last().contains("create=false|excl=false|trunc=false"))
        assertEquals("255", String(fake.entries["/sys/class/leds/test/brightness"]!!.content))

        // Block device write is hard rejected.
        expectCode("blockedDevice") { fs.write("/dev/block/sda1", "boom") }
        expectCode("payloadTooLarge") { fs.write("/data/local/tmp/big", "x".repeat(RootFsService.MAX_CHUNK_BYTES + 1)) }
    }

    @Test fun deleteProtectsRootMountpointsAndDoesNotFollowSymlinks() {
        val fake = FakeFsOps()
        fake.putDir("/data/local/tmp/victim")
        fake.putFile("/data/local/tmp/victim/keep.txt", "safe".toByteArray())
        fake.putDir("/data/local/tmp/tree")
        fake.putSymlink("/data/local/tmp/tree/link", "/data/local/tmp/victim")
        val fs = RootFsService(fake)

        for (protected in listOf("/", "/system", "/vendor", "/data", "/proc", "/sys", "/dev", "/data/..")) {
            expectCode("protectedPath") { fs.delete(protected, recursive = true) }
        }

        // Recursive delete removes the symlink itself, leaving target intact.
        fs.delete("/data/local/tmp/tree", recursive = true)
        assertNull(fake.lstat("/data/local/tmp/tree"))
        assertNotNull(fake.lstat("/data/local/tmp/victim/keep.txt"))
    }

    @Test fun listPaginatesDeterministicallyAndHandlesBrokenSymlinks() {
        val fake = FakeFsOps()
        fake.putFile("/data/local/tmp/dir/b.txt", "b".toByteArray())
        fake.putFile("/data/local/tmp/dir/a.txt", "a".toByteArray())
        fake.putSymlink("/data/local/tmp/dir/c.link", "/nonexistent")
        val fs = RootFsService(fake)

        val page1 = fs.list("/data/local/tmp/dir", limit = 2, cursor = 0)
        @Suppress("UNCHECKED_CAST")
        val entries1 = page1["entries"] as List<Map<String, Any?>>
        assertEquals(listOf("a.txt", "b.txt"), entries1.map { it["name"] })
        assertEquals(true, page1["hasMore"])
        assertEquals(2, page1["nextCursor"])

        val page2 = fs.list("/data/local/tmp/dir", limit = 2, cursor = 2)
        @Suppress("UNCHECKED_CAST")
        val entries2 = page2["entries"] as List<Map<String, Any?>>
        assertEquals(listOf("c.link"), entries2.map { it["name"] })
        assertEquals("symlink", entries2[0]["type"])
        assertEquals("/nonexistent", entries2[0]["linkTarget"])
        assertEquals(false, page2["hasMore"])
        assertNull(page2["nextCursor"])
    }

    @Test fun rootWireFramingAndHostServerDispatchRoundTrip() {
        val noiseAndMagic = ByteArrayOutputStream().apply {
            write("su: warning banner\n".toByteArray())
            write(RootWire.magic)
            RootWire.writeMap(this, mapOf("hello" to "world", "n" to 42))
        }.toByteArray()
        val input = ByteArrayInputStream(noiseAndMagic)
        RootWire.sync(input)
        val decoded = RootWire.readMap(input)!!
        assertEquals("world", decoded["hello"])
        assertEquals(42L, decoded["n"])

        val fake = FakeFsOps().apply { putFile("/data/local/tmp/hello.txt", "hi".toByteArray()) }
        val core = ShellJobCore { _, _ ->
            object : ShellOwnedProcess {
                override val stdout: InputStream = ByteArrayInputStream("ok\n".toByteArray())
                override val stderr: InputStream = ByteArrayInputStream(ByteArray(0))
                override fun waitFor(): Int = 0
                override fun terminate() = Unit
                override fun close() = Unit
            }
        }
        val server = RootHostServer(RootFsService(fake), core, uidProvider = { 0 })
        try {
            val probe = server.handle(mapOf("revision" to RootHostServer.REVISION, "op" to "probe"))
            assertEquals(true, probe["ok"])
            assertEquals(0, probe["uid"])
            val inst = probe["instance"] as String

            val read = server.handle(
                mapOf(
                    "revision" to RootHostServer.REVISION,
                    "instance" to inst,
                    "op" to "fs.read",
                    "params" to mapOf("path" to "/data/local/tmp/hello.txt"),
                ),
            )
            assertEquals(true, read["ok"])
            @Suppress("UNCHECKED_CAST")
            assertEquals("hi", (read["result"] as Map<String, Any?>)["data"])
        } finally {
            server.destroy()
        }
    }

    @Test fun blocksIntermediateSymlinkBypassAndSpecialFiles() {
        val fake = FakeFsOps()
        fake.putDir("/system")
        fake.putFile("/system/build.prop", "ro.build=1".toByteArray())
        fake.putBlock("/dev/block/sda1")
        fake.putBlock("/data/local/tmp/myblk")
        fake.putFifo("/data/local/tmp/pipe")
        fake.putSocket("/data/local/tmp/sock")
        fake.putFile("/data/local/tmp/regular.txt", "ok".toByteArray())
        fake.putSymlink("/data/local/tmp/rootlink", "/")
        fake.putSymlink("/data/local/tmp/blklink", "/dev/block")
        fake.putSymlink("/data/local/tmp/link_to_sda1", "/dev/block/sda1")
        fake.putSymlink("/data/local/tmp/link_to_fifo", "/data/local/tmp/pipe")
        fake.putSymlink("/data/local/tmp/link_to_sock", "/data/local/tmp/sock")
        val fs = RootFsService(fake)

        // Intermediate symlink cannot bypass protected mountpoint or /dev/block guards.
        expectCode("protectedPath") { fs.delete("/data/local/tmp/rootlink/system", recursive = true) }
        assertNotNull(fake.lstat("/system/build.prop"))
        expectCode("blockedDevice") { fs.delete("/data/local/tmp/blklink/sda1") }
        expectCode("blockedDevice") { fs.delete("/data/local/tmp/myblk") }

        expectCode("protectedPath") { fs.rename("/data/local/tmp/rootlink/system", "/data/local/tmp/moved") }
        expectCode("protectedPath") { fs.rename("/data/local/tmp/regular.txt", "/data/local/tmp/rootlink/system") }
        expectCode("blockedDevice") { fs.rename("/data/local/tmp/blklink/sda1", "/data/local/tmp/x") }

        // POSIX chmod follows symlinks; both rootlink and block device symlinks are rejected.
        expectCode("protectedPath") { fs.chmod("/data/local/tmp/rootlink", 0x1FF) }
        expectCode("protectedPath") { fs.chmod("/data/local/tmp/rootlink/system", 0x1FF) }
        expectCode("blockedDevice") { fs.chmod("/data/local/tmp/blklink/sda1", 0x1B6) }
        expectCode("blockedDevice") { fs.chmod("/data/local/tmp/link_to_sda1", 0x1B6) }

        expectCode("blockedDevice") { fs.read("/data/local/tmp/link_to_sda1") }
        expectCode("blockedDevice") { fs.write("/data/local/tmp/blklink/sda1", "boom") }
        expectCode("blockedDevice") { fs.write("/data/local/tmp/link_to_sda1", "boom") }
        expectCode("blockedDevice") { fs.mkdir("/data/local/tmp/blklink/sub") }

        // FIFOs, sockets, and symlinks pointing to them are rejected on both read and write.
        expectCode("unsupportedFileType") { fs.read("/data/local/tmp/pipe") }
        expectCode("unsupportedFileType") { fs.read("/data/local/tmp/link_to_fifo") }
        expectCode("unsupportedFileType") { fs.read("/data/local/tmp/sock") }
        expectCode("unsupportedFileType") { fs.write("/data/local/tmp/pipe", "x") }
        expectCode("unsupportedFileType") { fs.write("/data/local/tmp/link_to_fifo", "x") }
        expectCode("unsupportedFileType") { fs.write("/data/local/tmp/link_to_sock", "x") }

        // Unlinking the symlink itself (not traversing through it) still works without touching /.
        fs.delete("/data/local/tmp/rootlink")
        assertNull(fake.lstat("/data/local/tmp/rootlink"))
        assertNotNull(fake.lstat("/system/build.prop"))
    }

    @Test fun busyExecStartDoesNotClobberRunningJobCwd() {
        val fake = FakeFsOps().apply {
            putDir("/data/local/tmp/dir1")
            putDir("/data/local/tmp/dir2")
        }
        val allowLaunch = CountDownLatch(1)
        val releaseJob = CountDownLatch(1)
        val launchedCwd = AtomicReference<String?>()
        val launchedLatch = CountDownLatch(1)

        val core = ShellJobCore(
            maxTimeoutMs = RootHostServer.MAX_EXEC_TIMEOUT_MS,
            maxOutputBytes = RootHostServer.MAX_EXEC_OUTPUT_BYTES,
        ) { _, _, cwd ->
            allowLaunch.await(3, TimeUnit.SECONDS)
            launchedCwd.set(cwd)
            launchedLatch.countDown()
            object : ShellOwnedProcess {
                override val stdout: InputStream = ByteArrayInputStream("ok\n".toByteArray())
                override val stderr: InputStream = ByteArrayInputStream(ByteArray(0))
                override fun waitFor(): Int {
                    releaseJob.await(3, TimeUnit.SECONDS)
                    return 0
                }
                override fun terminate() = releaseJob.countDown()
                override fun close() = releaseJob.countDown()
            }
        }
        val server = RootHostServer(RootFsService(fake), core, uidProvider = { 0 })
        try {
            val probe = server.handle(mapOf("revision" to RootHostServer.REVISION, "op" to "probe"))
            val inst = probe["instance"] as String

            val first = server.handle(
                mapOf(
                    "revision" to RootHostServer.REVISION,
                    "instance" to inst,
                    "op" to "exec.start",
                    "params" to mapOf("jobId" to "job-1", "command" to "pwd", "cwd" to "/data/local/tmp/dir1"),
                ),
            )
            assertEquals(true, first["ok"])

            // Second start while job-1 is active (and before job-1 even ran launch) must be rejected
            // with busy and must NOT alter job-1's cwd.
            val second = server.handle(
                mapOf(
                    "revision" to RootHostServer.REVISION,
                    "instance" to inst,
                    "op" to "exec.start",
                    "params" to mapOf("jobId" to "job-2", "command" to "pwd", "cwd" to "/data/local/tmp/dir2"),
                ),
            )
            assertEquals(true, second["ok"])
            @Suppress("UNCHECKED_CAST")
            assertEquals("busy", (second["result"] as Map<String, Any?>)["errorCode"])

            allowLaunch.countDown()
            assertTrue(launchedLatch.await(3, TimeUnit.SECONDS))
            assertEquals("/data/local/tmp/dir1", launchedCwd.get())
            releaseJob.countDown()
        } finally {
            allowLaunch.countDown()
            releaseJob.countDown()
            server.destroy()
        }
    }

    @Test fun daemonDisconnectImmediatelyAbortsInFlightSuProbeWithoutBlocking() {
        val spawned = CountDownLatch(1)
        val destroyed = CountDownLatch(1)
        val connectDone = CountDownLatch(1)
        val connectError = AtomicReference<String?>()
        val unblocker = Object()
        val closed = java.util.concurrent.atomic.AtomicBoolean(false)

        val hangingSu = object : Process() {
            private val out = ByteArrayOutputStream()
            private val err = ByteArrayInputStream(ByteArray(0))
            private val input = object : InputStream() {
                override fun read(): Int {
                    synchronized(unblocker) {
                        while (!closed.get()) unblocker.wait(200)
                    }
                    return -1
                }
            }
            override fun getOutputStream(): OutputStream = out
            override fun getInputStream(): InputStream = input
            override fun getErrorStream(): InputStream = err
            override fun waitFor(): Int = 1
            override fun exitValue(): Int = 1
            override fun destroy() {
                closed.set(true)
                synchronized(unblocker) { unblocker.notifyAll() }
                destroyed.countDown()
            }
            override fun destroyForcibly(): Process { destroy(); return this }
            override fun isAlive(): Boolean = !closed.get()
        }

        val ctx = object : ContextWrapper(null) {}
        val daemon = RootHostDaemon(
            context = ctx,
            spawn = { spawned.countDown(); hangingSu },
            initialProbeTimeoutMs = 30_000L,
            commandProvider = { listOf("su", "-c", "hang") },
        )
        Thread({
            try {
                daemon.connect()
            } catch (e: RootDaemonException) {
                connectError.set(e.code)
            } finally {
                connectDone.countDown()
            }
        }, "daemon-connect-test").apply { isDaemon = true; start() }

        assertTrue(spawned.await(2, TimeUnit.SECONDS))
        Thread.sleep(50)

        val startMs = System.nanoTime()
        daemon.disconnect()
        val disconnectMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startMs)
        assertTrue("disconnect() must not block on 30s probe, took ${disconnectMs}ms", disconnectMs < 1_000L)
        assertTrue("In-flight su candidate must be destroyed", destroyed.await(2, TimeUnit.SECONDS))
        assertTrue("connect() must unblock promptly", connectDone.await(2, TimeUnit.SECONDS))
        assertEquals("cancelled", connectError.get())
    }

    @Test fun symlinkFollowedByDotDotResolvesPosixOrderForWriteRenameAndDelete() {
        val fake = FakeFsOps()
        fake.putDir("/data/adb/config")
        fake.putFile("/data/adb/settings", "original".toByteArray())
        fake.putFile("/data/local/tmp/settings", "unrelated".toByteArray())
        fake.putSymlink("/data/local/tmp/link", "/data/adb/config")
        fake.putDir("/system/bin")
        fake.putSymlink("/data/local/tmp/syslink", "/system/bin")
        val fs = RootFsService(fake)

        // POSIX resolves symlink BEFORE `..`: /data/local/tmp/link/../settings -> /data/adb/settings.
        val wr = fs.write("/data/local/tmp/link/../settings", "updated")
        assertEquals("/data/adb/settings", wr["path"])
        assertEquals("updated", String(fake.entries["/data/adb/settings"]!!.content))
        assertEquals("unrelated", String(fake.entries["/data/local/tmp/settings"]!!.content))

        // Rename through symlink/.. moves /data/adb/settings, leaving /data/local/tmp/settings untouched.
        val rn = fs.rename("/data/local/tmp/link/../settings", "/data/local/tmp/link/../settings.bak")
        assertEquals("/data/adb/settings.bak", rn["to"])
        assertNull(fake.lstat("/data/adb/settings"))
        assertEquals("updated", String(fake.entries["/data/adb/settings.bak"]!!.content))
        assertEquals("unrelated", String(fake.entries["/data/local/tmp/settings"]!!.content))

        // Delete through symlink/.. deletes /data/adb/settings.bak, leaving /data/local/tmp/settings untouched.
        fs.delete("/data/local/tmp/link/../settings.bak")
        assertNull(fake.lstat("/data/adb/settings.bak"))
        assertNotNull(fake.lstat("/data/local/tmp/settings"))

        // Symlink to /system/bin followed by `..` resolves to protected /system and is refused.
        expectCode("protectedPath") { fs.delete("/data/local/tmp/syslink/..", recursive = true) }
    }

    @Test fun writeToCharacterDeviceNeverRenamesOverDeviceNode() {
        val fake = FakeFsOps()
        fake.putChar("/dev/testchar")
        val fs = RootFsService(fake)

        val res = fs.write("/dev/testchar", "ping", encoding = "utf8")
        assertEquals(false, res["atomic"])
        assertTrue("Character device write must never rename a temp file over the node", fake.renames.isEmpty())
        assertEquals("char", fake.entries["/dev/testchar"]?.type)
        assertEquals("ping", String(fake.entries["/dev/testchar"]!!.content))
        assertTrue(fake.openWrites.last().contains("create=false|excl=false|trunc=false"))
    }

    @Test fun executeCommandFailsFastOnMissingJobSnapshotWithoutDisconnectingDaemon() {
        val queueIn = java.util.concurrent.LinkedBlockingQueue<Map<String, Any?>>()
        val toHost = java.io.PipedOutputStream()
        val hostReads = java.io.PipedInputStream(toHost, 65536)
        val fromHost = java.io.PipedOutputStream()
        val daemonReads = java.io.PipedInputStream(fromHost, 65536)
        val destroyed = java.util.concurrent.atomic.AtomicBoolean(false)

        Thread({
            try {
                fromHost.write(RootWire.magic)
                fromHost.flush()
                while (!destroyed.get()) {
                    val req = RootWire.readMap(hostReads) ?: break
                    queueIn.offer(req)
                    val op = req["op"] as? String
                    val reply = when (op) {
                        "probe" -> mapOf("ok" to true, "revision" to RootHostServer.REVISION, "instance" to "i1", "uid" to 0)
                        "exec.start" -> mapOf(
                            "ok" to true,
                            "result" to mapOf("ok" to true, "jobId" to "j1", "started" to true, "done" to false),
                        )
                        "exec.poll" -> mapOf(
                            "ok" to true,
                            "result" to mapOf("ok" to false, "errorCode" to "jobNotFound"),
                        )
                        else -> mapOf("ok" to true)
                    }
                    RootWire.writeMap(fromHost, reply)
                }
            } catch (_: Exception) {
            } finally {
                runCatching { fromHost.close() }
            }
        }, "fake-poll-err-host").apply { isDaemon = true; start() }

        val proc = object : Process() {
            private val err = ByteArrayInputStream(ByteArray(0))
            override fun getOutputStream(): OutputStream = toHost
            override fun getInputStream(): InputStream = daemonReads
            override fun getErrorStream(): InputStream = err
            override fun waitFor(): Int = 0
            override fun exitValue(): Int = 0
            override fun destroy() {
                destroyed.set(true)
                runCatching { toHost.close() }
                runCatching { fromHost.close() }
            }
            override fun destroyForcibly(): Process { destroy(); return this }
            override fun isAlive(): Boolean = !destroyed.get()
        }

        val daemon = RootHostDaemon(
            context = object : ContextWrapper(null) {},
            spawn = { proc },
            commandProvider = { listOf("su", "-c", "fake") },
        )
        try {
            val startMs = System.nanoTime()
            try {
                daemon.executeCommand("j1", "echo hi", 30_000L, null, 4096) { true }
                fail("Expected RootDaemonException(jobNotFound)")
            } catch (e: RootDaemonException) {
                assertEquals("jobNotFound", e.code)
            }
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startMs)
            assertTrue("Should fail fast instead of waiting 30s deadline (took ${elapsedMs}ms)", elapsedMs < 2_000L)
            assertTrue("Shared daemon must remain connected after terminal poll error", daemon.connected)
        } finally {
            daemon.disconnect()
        }
    }
}
