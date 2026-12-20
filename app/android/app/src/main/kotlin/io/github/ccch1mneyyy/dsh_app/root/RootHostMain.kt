package io.github.ccch1mneyyy.dsh_app.root

import android.content.Context
import android.os.Process
import io.github.ccch1mneyyy.dsh_app.phone.background.RootCommands
import io.github.ccch1mneyyy.dsh_app.phone.background.RootProcess
import io.github.ccch1mneyyy.dsh_app.phone.shell.AndroidShellProcess
import io.github.ccch1mneyyy.dsh_app.phone.shell.ShellJobCore
import io.github.ccch1mneyyy.dsh_app.phone.shell.ShellProtocol
import java.io.FileDescriptor
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

internal class RootDaemonException(val code: String, override val message: String = code) : Exception(message)

/** Pure dispatch server run inside UID 0 [RootHostMain]; also directly unit-testable on JVM. */
internal class RootHostServer(
    private val fs: RootFsService,
    private val execCore: ShellJobCore,
    private val uidProvider: () -> Int = { Process.myUid() },
) {
    private val instance = UUID.randomUUID().toString()

    fun handle(request: Map<String, Any?>): Map<String, Any?> {
        if (request["revision"] != REVISION) return error("protocolMismatch", "Protocol revision mismatch")
        val op = request["op"] as? String ?: return error("invalid", "Missing op")
        if (op == "probe") {
            return mapOf(
                "ok" to true,
                "revision" to REVISION,
                "instance" to instance,
                "uid" to uidProvider(),
            )
        }
        if (request["instance"] != instance) return error("identityChanged", "Host instance mismatch")
        if (op == "destroy") {
            execCore.destroy()
            return mapOf("ok" to true)
        }
        @Suppress("UNCHECKED_CAST")
        val params = (request["params"] as? Map<String, Any?>) ?: emptyMap()
        return try {
            when (op) {
                "fs.stat" -> ok(fs.stat(reqStr(params, "path"), params["followSymlinks"] == true))
                "fs.list" -> ok(
                    fs.list(
                        reqStr(params, "path"),
                        optInt(params, "limit") ?: RootFsService.DEFAULT_LIST_LIMIT,
                        optInt(params, "cursor") ?: 0,
                    ),
                )
                "fs.read" -> ok(
                    fs.read(
                        reqStr(params, "path"),
                        optLong(params, "offset") ?: 0L,
                        optInt(params, "maxBytes") ?: RootFsService.DEFAULT_READ_BYTES,
                        (params["encoding"] as? String) ?: "auto",
                    ),
                )
                "fs.write" -> {
                    val data = (params["data"] ?: params["content"]) as? String
                        ?: throw RootFsError("invalid", "Missing write data")
                    val modeRaw = params["mode"] ?: params["permissions"]
                    val mode = if (modeRaw != null) {
                        RootFsService.parseMode(modeRaw) ?: throw RootFsError("invalid", "Invalid mode")
                    } else null
                    ok(
                        fs.write(
                            path = reqStr(params, "path"),
                            data = data,
                            encoding = (params["encoding"] as? String) ?: "utf8",
                            offset = optLong(params, "offset") ?: 0L,
                            truncate = (params["truncate"] as? Boolean) ?: true,
                            mode = mode,
                            createParents = (params["createParents"] as? Boolean) ?: false,
                            atomic = (params["atomic"] as? Boolean) ?: true,
                        ),
                    )
                }
                "fs.mkdir" -> {
                    val modeRaw = params["mode"]
                    val mode = if (modeRaw != null) {
                        RootFsService.parseMode(modeRaw) ?: throw RootFsError("invalid", "Invalid mode")
                    } else 0x1ED
                    ok(
                        fs.mkdir(
                            reqStr(params, "path"),
                            recursive = (params["recursive"] as? Boolean) ?: (params["parents"] as? Boolean) ?: false,
                            mode = mode,
                        ),
                    )
                }
                "fs.delete" -> ok(fs.delete(reqStr(params, "path"), recursive = (params["recursive"] as? Boolean) ?: false))
                "fs.rename" -> {
                    val from = (params["path"] ?: params["from"]) as? String
                        ?: throw RootFsError("invalid", "Missing source path")
                    ok(fs.rename(from, reqStr(params, "to")))
                }
                "fs.chmod" -> {
                    val mode = RootFsService.parseMode(params["mode"])
                        ?: throw RootFsError("invalid", "Missing or invalid mode")
                    ok(fs.chmod(reqStr(params, "path"), mode))
                }
                "exec.start" -> handleExecStart(params)
                "exec.poll" -> ok(execCore.poll(reqStr(params, "jobId")))
                "exec.cancel" -> ok(execCore.cancel(reqStr(params, "jobId")))
                else -> error("invalid", "Unknown operation: $op")
            }
        } catch (e: RootFsError) {
            error(e.code, e.message)
        } catch (_: Exception) {
            error("ioError", "Operation failed")
        }
    }

    private fun handleExecStart(params: Map<String, Any?>): Map<String, Any?> {
        val jobId = reqStr(params, "jobId")
        val command = reqStr(params, "command")
        val timeoutMs = optLong(params, "timeoutMs") ?: DEFAULT_EXEC_TIMEOUT_MS
        if (timeoutMs !in 100L..MAX_EXEC_TIMEOUT_MS) return error("invalid", "timeoutMs out of range")
        val maxOutputBytes = (optInt(params, "maxOutputBytes") ?: MAX_EXEC_OUTPUT_BYTES).coerceIn(1, MAX_EXEC_OUTPUT_BYTES)
        val cwd = params["cwd"] as? String
        val resolvedCwd = if (cwd != null) {
            val st = fs.stat(cwd, followSymlinks = true)
            if (st["type"] != "dir") return error("notDirectory", "cwd is not a directory")
            st["path"] as String
        } else {
            "/data/local/tmp"
        }
        val snap = execCore.start(jobId, command, timeoutMs, maxOutputBytes, resolvedCwd)
        return ok(snap)
    }

    fun destroy() = execCore.destroy()

    private fun reqStr(params: Map<String, Any?>, key: String): String =
        params[key] as? String ?: throw RootFsError("invalid", "Missing $key")

    private fun optInt(params: Map<String, Any?>, key: String): Int? = when (val v = params[key]) {
        is Int -> v
        is Long -> v.toInt()
        else -> null
    }

    private fun optLong(params: Map<String, Any?>, key: String): Long? = when (val v = params[key]) {
        is Int -> v.toLong()
        is Long -> v
        else -> null
    }

    private fun ok(result: Map<String, Any?>): Map<String, Any?> = mapOf("ok" to true, "result" to result)
    private fun error(code: String, message: String): Map<String, Any?> =
        mapOf("ok" to false, "errorCode" to code, "message" to message)

    companion object {
        const val REVISION = "dsh.root-host.v1"
        const val DEFAULT_EXEC_TIMEOUT_MS = 30_000L
        const val MAX_EXEC_TIMEOUT_MS = 120_000L
        const val MAX_EXEC_OUTPUT_BYTES = 256 * 1024
    }
}

/** Resident UID 0 `app_process` entrypoint: direct POSIX fs ops + ShellJobCore exec. */
@androidx.annotation.Keep
object RootHostMain {
    @JvmStatic
    fun main(args: Array<String>) {
        val classpath = System.getenv("CLASSPATH") ?: System.getProperty("java.class.path").orEmpty()
        val execCore = ShellJobCore(
            maxTimeoutMs = RootHostServer.MAX_EXEC_TIMEOUT_MS,
            maxOutputBytes = RootHostServer.MAX_EXEC_OUTPUT_BYTES,
        ) { command, timeoutMs, cwd ->
            AndroidShellProcess(command, timeoutMs, classpath, cwd ?: "/data/local/tmp")
        }
        val server = RootHostServer(RootFsService(AndroidOsRootFsOps), execCore)
        val output = FileOutputStream(FileDescriptor.out)
        try {
            output.write(RootWire.magic)
            output.flush()
            while (true) {
                val request = RootWire.readMap(System.`in`) ?: break
                val reply = server.handle(request)
                RootWire.writeMap(output, reply)
                if (request["op"] == "destroy") break
            }
        } catch (_: Exception) {
            // Protocol or pipe loss terminates the host cleanly without writing stdout noise.
        } finally {
            server.destroy()
        }
    }
}

/** App-side client managing the single resident UID 0 [RootHostMain] process. */
internal class RootHostDaemon(
    private val context: Context,
    private val spawn: (List<String>) -> java.lang.Process = RootProcess::startSu,
    private val initialProbeTimeoutMs: Long = INITIAL_PROBE_TIMEOUT_MS,
    private val commandProvider: () -> List<String> = {
        val info = context.applicationInfo
        RootCommands.appProcessFor(
            RootHostMain::class.java.name,
            info.sourceDir,
            info.splitSourceDirs.orEmpty().toList(),
        )
    },
) {
    private class Session(val process: java.lang.Process) {
        val closed = AtomicBoolean(false)
        val io = Executors.newSingleThreadExecutor { task ->
            Thread(task, "dsh-root-host-rpc").apply { isDaemon = true }
        }
        val serial = Any()
        var synced = false
        @Volatile var instance: String? = null
        @Volatile var uid: Int = -1

        init {
            // Drain stderr continuously so su / root-manager warnings never block the pipe.
            thread(isDaemon = true, name = "dsh-root-host-stderr") {
                runCatching {
                    val err = process.errorStream
                    val buf = ByteArray(4096)
                    while (err.read(buf) >= 0) {
                    }
                }
            }
        }

        fun alive(): Boolean = !closed.get() && process.isAlive

        fun exchange(
            request: Map<String, Any?>,
            timeoutMs: Long,
            stillWanted: () -> Boolean = { true },
        ): Map<String, Any?> = synchronized(serial) {
            if (!stillWanted()) throw RootDaemonException("cancelled", "Root host request cancelled")
            if (!alive()) throw RootDaemonException("unavailable", "Root daemon disconnected")
            val future = io.submit(Callable {
                if (!synced) {
                    RootWire.sync(process.inputStream)
                    synced = true
                }
                RootWire.writeMap(process.outputStream, request)
                RootWire.readMap(process.inputStream) ?: throw IOException("transportLost")
            })
            try {
                future.get(timeoutMs.coerceAtLeast(1L), TimeUnit.MILLISECONDS)
            } catch (_: TimeoutException) {
                future.cancel(true)
                close()
                throw RootDaemonException("timeout", "Root host request timed out")
            } catch (_: InterruptedException) {
                future.cancel(true)
                close()
                Thread.currentThread().interrupt()
                throw RootDaemonException("cancelled", "Root host request interrupted")
            } catch (e: Exception) {
                future.cancel(true)
                close()
                val cause = e.cause
                if (cause is RootDaemonException) throw cause
                throw RootDaemonException("unavailable", "Root host communication failed")
            }
        }

        fun close() {
            if (!closed.compareAndSet(false, true)) return
            val inst = instance
            io.shutdownNow()
            thread(isDaemon = true, name = "dsh-root-host-close") {
                if (inst != null && synced) {
                    runCatching {
                        RootWire.writeMap(
                            process.outputStream,
                            mapOf("revision" to RootHostServer.REVISION, "instance" to inst, "op" to "destroy"),
                        )
                    }
                }
                runCatching { process.outputStream.close() }
                runCatching { process.destroyForcibly() }
                runCatching { process.inputStream.close() }
                runCatching { process.errorStream.close() }
            }
        }
    }

    private val connectGuard = Object()
    private var generation = 0L
    private var connecting = false
    @Volatile private var session: Session? = null
    private var inFlight: Session? = null

    val connected: Boolean get() = session?.alive() == true

    /** Connects (or reuses) the UID 0 host daemon; allows 30s on initial su authorization prompt. */
    fun connect(): Int {
        session?.takeIf { it.alive() && it.uid == 0 }?.let { return it.uid }
        val ticket: Long
        synchronized(connectGuard) {
            val initialGen = generation
            while (connecting) {
                try {
                    connectGuard.wait(100L)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    throw RootDaemonException("cancelled", "Root connection interrupted")
                }
                if (generation != initialGen) {
                    throw RootDaemonException("cancelled", "Root connection cancelled")
                }
            }
            session?.takeIf { it.alive() && it.uid == 0 }?.let { return it.uid }
            session?.close()
            session = null
            connecting = true
            ticket = generation
        }

        var candidate: Session? = null
        var published = false
        return try {
            val cmd = commandProvider()
            val proc = try {
                spawn(cmd)
            } catch (_: Exception) {
                throw RootDaemonException("unavailable", "Unable to start su")
            }
            candidate = Session(proc)
            val admitted = synchronized(connectGuard) {
                if (generation != ticket) false else {
                    inFlight = candidate
                    true
                }
            }
            if (!admitted) {
                throw RootDaemonException("cancelled", "Root connection cancelled")
            }
            val reply = candidate.exchange(
                mapOf("revision" to RootHostServer.REVISION, "op" to "probe"),
                initialProbeTimeoutMs,
            )
            val ok = reply["ok"] == true
            val rev = reply["revision"] as? String
            val uid = when (val u = reply["uid"]) {
                is Int -> u
                is Long -> u.toInt()
                else -> -1
            }
            val inst = reply["instance"] as? String
            if (!ok || rev != RootHostServer.REVISION || uid != 0 || inst.isNullOrBlank()) {
                throw RootDaemonException("denied", "Root authorization failed")
            }
            candidate.instance = inst
            candidate.uid = uid
            synchronized(connectGuard) {
                if (generation != ticket) {
                    throw RootDaemonException("cancelled", "Root connection cancelled")
                }
                session = candidate
                published = true
            }
            uid
        } catch (e: RootDaemonException) {
            if (synchronized(connectGuard) { generation != ticket }) {
                throw RootDaemonException("cancelled", "Root connection cancelled")
            }
            throw e
        } catch (_: Exception) {
            if (synchronized(connectGuard) { generation != ticket }) {
                throw RootDaemonException("cancelled", "Root connection cancelled")
            }
            throw RootDaemonException("unavailable", "Root host startup failed")
        } finally {
            synchronized(connectGuard) {
                if (inFlight === candidate) inFlight = null
                connecting = false
                connectGuard.notifyAll()
            }
            if (!published) candidate?.close()
        }
    }

    @Suppress("UNCHECKED_CAST")
    fun call(
        op: String,
        params: Map<String, Any?> = emptyMap(),
        timeoutMs: Long = RPC_TIMEOUT_MS,
        stillWanted: () -> Boolean = { true },
    ): Map<String, Any?> {
        if (!stillWanted()) throw RootDaemonException("cancelled", "Root host request cancelled")
        connect()
        if (!stillWanted()) throw RootDaemonException("cancelled", "Root host request cancelled")
        val active = session ?: throw RootDaemonException("unavailable", "Root host not connected")
        val reply = active.exchange(
            mapOf(
                "revision" to RootHostServer.REVISION,
                "instance" to active.instance,
                "op" to op,
                "params" to params,
            ),
            timeoutMs,
            stillWanted,
        )
        if (reply["ok"] == true) {
            return (reply["result"] as? Map<String, Any?>) ?: emptyMap()
        }
        val code = (reply["errorCode"] as? String) ?: "ioError"
        val message = (reply["message"] as? String) ?: code
        throw RootDaemonException(code, message)
    }

    fun executeCommand(
        jobId: String,
        command: String,
        timeoutMs: Long,
        cwd: String?,
        maxOutputBytes: Int,
        stillWanted: () -> Boolean,
    ): Map<String, Any?> {
        ShellProtocol.commandError(command)?.let { throw RootDaemonException("invalid", "Invalid command") }
        val boundedTimeout = timeoutMs.coerceIn(100L, RootHostServer.MAX_EXEC_TIMEOUT_MS)
        val boundedOutput = maxOutputBytes.coerceIn(1, RootHostServer.MAX_EXEC_OUTPUT_BYTES)
        val startedAt = System.nanoTime()

        val startParams = linkedMapOf<String, Any?>(
            "jobId" to jobId,
            "command" to command,
            "timeoutMs" to boundedTimeout,
            "maxOutputBytes" to boundedOutput,
        )
        if (cwd != null) startParams["cwd"] = cwd

        var snapshot = requireJobSnapshot(call("exec.start", startParams, stillWanted = stillWanted), jobId)
        if (snapshot["ok"] != true && snapshot["done"] != true) {
            val code = (snapshot["errorCode"] as? String) ?: "ioError"
            throw RootDaemonException(code, code)
        }

        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(boundedTimeout + 3_000L)
        var cancelSent = false
        while (snapshot["done"] != true) {
            if (!stillWanted() && !cancelSent) {
                runCatching { call("exec.cancel", mapOf("jobId" to jobId)) }
                cancelSent = true
            }
            if (System.nanoTime() > deadline) {
                runCatching { call("exec.cancel", mapOf("jobId" to jobId)) }
                disconnect()
                throw RootDaemonException("timeout", "Command exceeded deadline")
            }
            try {
                Thread.sleep(50)
            } catch (_: InterruptedException) {
                runCatching { call("exec.cancel", mapOf("jobId" to jobId)) }
                Thread.currentThread().interrupt()
                throw RootDaemonException("cancelled", "Command cancelled")
            }
            snapshot = requireJobSnapshot(call("exec.poll", mapOf("jobId" to jobId)), jobId)
        }

        val durationMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startedAt).coerceAtLeast(0L)
        val errorCode = snapshot["errorCode"] as? String
        if (errorCode == "outputIncomplete") disconnect()
        if (snapshot["cancelled"] == true) throw RootDaemonException("cancelled", "Command cancelled")
        if (errorCode != null && errorCode != "timeout" && errorCode != "outputIncomplete") {
            throw RootDaemonException(errorCode, errorCode)
        }
        val exitCode = when (val c = snapshot["exitCode"]) {
            is Int -> c
            is Long -> c.toInt()
            else -> null
        }
        return linkedMapOf(
            "exitCode" to exitCode,
            "signal" to null,
            "stdout" to (snapshot["stdout"] as? String).orEmpty(),
            "stderr" to (snapshot["stderr"] as? String).orEmpty(),
            "truncated" to (snapshot["truncated"] == true),
            "timedOut" to (snapshot["timedOut"] == true),
            "durationMs" to durationMs,
        )
    }

    private fun requireJobSnapshot(snapshot: Map<String, Any?>, jobId: String): Map<String, Any?> {
        if (snapshot["jobId"] != jobId || snapshot["done"] !is Boolean) {
            val code = (snapshot["errorCode"] as? String) ?: "ioError"
            throw RootDaemonException(code, code)
        }
        return snapshot
    }

    fun cancelJob(jobId: String) {
        val active = session ?: return
        if (!active.alive()) return
        runCatching {
            active.exchange(
                mapOf(
                    "revision" to RootHostServer.REVISION,
                    "instance" to active.instance,
                    "op" to "exec.cancel",
                    "params" to mapOf("jobId" to jobId),
                ),
                RPC_TIMEOUT_MS,
            )
        }
    }

    fun disconnect() {
        val oldSession: Session?
        val oldInFlight: Session?
        synchronized(connectGuard) {
            generation++
            oldSession = session
            session = null
            oldInFlight = inFlight
            inFlight = null
            connectGuard.notifyAll()
        }
        oldInFlight?.close()
        oldSession?.close()
    }

    companion object {
        const val INITIAL_PROBE_TIMEOUT_MS = 30_000L
        const val RPC_TIMEOUT_MS = 15_000L
    }
}
