package io.github.ccch1mneyyy.dsh_app.root

import android.net.LocalServerSocket
import android.net.LocalSocket
import android.os.Process
import android.system.Os
import android.system.OsConstants
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneBridge
import io.github.ccch1mneyyy.dsh_app.phone.shell.ShellProtocol
import java.io.BufferedInputStream
import java.io.Closeable
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Collections
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.thread

enum class RootApprovalPolicy(val wire: String) {
    ASK_EVERY_TIME("askEveryTime"),
    ASK_FOR_WRITES("askForWrites"),
    TIMED_SESSION("timedSession"),
    ;

    companion object {
        fun parse(raw: String?): RootApprovalPolicy? = entries.firstOrNull { it.wire == raw }
    }
}

/**
 * Local native bridge exposing Root RPC (`root.status`, `root.exec`, `root.fs.*`, `root.cancel`)
 * over abstract Unix socket (`dsh-app.root.<hex>`, `SO_PEERCRED` same-UID) with loopback TCP
 * fallback and 256-bit token authentication.
 *
 * Approval policies are strictly native-UI-owned: this bridge never accepts policy mutations or
 * client-supplied bypass flags. Disconnecting a client immediately cancels all in-flight work.
 */
internal class RootHostBridge(
    private val backend: Backend,
    private val log: (String) -> Unit = {},
    private val myUidProvider: () -> Int = ::defaultMyUid,
    private val enableAbstractSocket: Boolean = true,
) {
    interface Backend {
        fun isGateUnlocked(): Boolean
        fun isBridgeEnabled(): Boolean
        fun isLocked(): Boolean
        fun policy(): RootApprovalPolicy
        fun sessionExpiresAt(): Long?
        fun statusPayload(): Map<String, Any?>
        fun confirm(client: String, method: String, summary: String, stillWanted: () -> Boolean): RootConfirmation.Outcome
        fun execute(
            jobId: String,
            command: String,
            timeoutMs: Long,
            cwd: String?,
            maxOutputBytes: Int,
            stillWanted: () -> Boolean,
        ): Map<String, Any?>
        fun cancelJob(jobId: String)
        fun fsCall(op: String, params: Map<String, Any?>, stillWanted: () -> Boolean): Map<String, Any?>
        fun recordAudit(client: String, method: String, target: String, outcome: String)
    }

    private class InFlight(
        val jobId: String? = null,
        val cancelled: AtomicBoolean = AtomicBoolean(false),
    )

    @Volatile private var running = false
    @Volatile var endpoint: RootGuest.Endpoint? = null
        private set

    private var local: LocalServerSocket? = null
    private var tcp: ServerSocket? = null
    private val open = Collections.synchronizedSet(HashSet<Closeable>())
    private val slots = Semaphore(MAX_CONNECTIONS)
    private val globalInFlight = Semaphore(MAX_IN_FLIGHT_GLOBAL)
    private val calls = Executors.newCachedThreadPool { r ->
        Thread(r, "dsh-root-bridge-call").apply { isDaemon = true }
    }
    private val authed = AtomicInteger()

    val listening: Boolean get() = running
    val authenticatedConnections: Int get() = authed.get()

    @Synchronized
    fun start(withTcp: Boolean = false): RootGuest.Endpoint {
        stop()
        val token = hex(32)
        var abstractName: String? = null
        var lastErr: Throwable? = null
        if (enableAbstractSocket) {
            for (attempt in 0 until 3) {
                val candidate = "dsh-app.root." + hex(12)
                try {
                    local = LocalServerSocket(candidate)
                    abstractName = candidate
                    break
                } catch (t: Throwable) {
                    lastErr = t
                }
            }
            if (abstractName == null) {
                log("[dsh-app] root bridge: abstract socket unavailable (${lastErr?.message}); using loopback TCP")
            }
        }
        var port: Int? = null
        if (withTcp || abstractName == null) {
            tcp = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1")).also { port = it.localPort }
        }
        running = true
        authed.set(0)
        val ep = RootGuest.Endpoint(abstractName, port, token)
        endpoint = ep
        local?.let { s -> thread(name = "dsh-root-accept", isDaemon = true) { acceptLocal(s, token) } }
        tcp?.let { s -> thread(name = "dsh-root-accept-tcp", isDaemon = true) { acceptTcp(s, token) } }
        log(
            "[dsh-app] root bridge listening" +
                (abstractName?.let { " on @$it" } ?: "") +
                (port?.let { " and 127.0.0.1:$it" } ?: ""),
        )
        return ep
    }

    @Synchronized
    fun addTcp(): RootGuest.Endpoint? {
        val ep = endpoint ?: return null
        if (!running) return null
        if (ep.tcpPort != null) return ep
        val s = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        tcp = s
        val next = ep.copy(tcpPort = s.localPort)
        endpoint = next
        thread(name = "dsh-root-accept-tcp", isDaemon = true) { acceptTcp(s, ep.token) }
        log("[dsh-app] root bridge: added loopback fallback on 127.0.0.1:${s.localPort}")
        return next
    }

    @Synchronized
    fun stop() {
        if (!running && local == null && tcp == null) return
        running = false
        endpoint = null
        local?.let { s ->
            runCatching { Os.shutdown(s.fileDescriptor, OsConstants.SHUT_RDWR) }
            runCatching { s.close() }
        }
        local = null
        tcp?.let { runCatching { it.close() } }
        tcp = null
        synchronized(open) {
            open.forEach { runCatching { it.close() } }
            open.clear()
        }
    }

    private fun current(token: String): Boolean = running && endpoint?.token == token

    private fun acceptLocal(server: LocalServerSocket, token: String) {
        while (current(token)) {
            val sock: LocalSocket = try {
                server.accept()
            } catch (e: Exception) {
                if (current(token)) log("[dsh-app] root bridge: accept failed: ${e.message}")
                return
            }
            if (!current(token)) {
                runCatching { sock.close() }
                return
            }
            val uid = try {
                sock.peerCredentials.uid
            } catch (_: Throwable) {
                -1
            }
            if (uid != myUidProvider()) {
                log("[dsh-app] root bridge: refused connection from uid $uid")
                runCatching { sock.close() }
                continue
            }
            serve(sock, sock.inputStream, sock.outputStream, token) { ms -> runCatching { sock.soTimeout = ms } }
        }
    }

    private fun acceptTcp(server: ServerSocket, token: String) {
        while (current(token)) {
            val sock: Socket = try {
                server.accept()
            } catch (e: Exception) {
                if (current(token)) log("[dsh-app] root bridge: tcp accept failed: ${e.message}")
                return
            }
            if (!current(token)) {
                runCatching { sock.close() }
                return
            }
            val peerUid = PhoneBridge.loopbackPeerUid(sock.port, server.localPort)
            val expectedUid = myUidProvider()
            if (peerUid != null && expectedUid >= 0 && peerUid != expectedUid) {
                log("[dsh-app] root bridge: refused tcp connection from uid $peerUid")
                runCatching { sock.close() }
                continue
            }
            serve(sock, sock.getInputStream(), sock.getOutputStream(), token) { ms -> runCatching { sock.soTimeout = ms } }
        }
    }

    private fun serve(sock: Closeable, raw: InputStream, output: OutputStream, token: String, setTimeout: (Int) -> Unit) {
        val input = BufferedInputStream(raw)
        val admitted = synchronized(this) {
            if (!current(token) || !slots.tryAcquire()) false
            else {
                open += sock
                true
            }
        }
        if (!admitted) {
            runCatching { sock.close() }
            return
        }
        thread(name = "dsh-root-conn", isDaemon = true) {
            val inFlight = ConcurrentHashMap<String, InFlight>()
            val connInFlight = Semaphore(MAX_IN_FLIGHT_PER_CONN)
            val disconnected = AtomicBoolean(false)
            val writeLock = Any()
            fun sendMap(map: Map<String, Any?>) {
                val payload = (Json.write(map) + "\n").toByteArray(Charsets.UTF_8)
                synchronized(writeLock) {
                    output.write(payload)
                    output.flush()
                }
            }
            try {
                setTimeout(HELLO_TIMEOUT_MS)
                val helloLine = PhoneBridge.readLine(input, MAX_HELLO) ?: return@thread
                val hello = parseHello(helloLine, token)
                if (hello == null) {
                    runCatching {
                        sendMap(
                            mapOf(
                                "dshRoot" to 1,
                                "ok" to false,
                                "error" to mapOf("code" to "unauthorized", "message" to "Invalid root bridge handshake"),
                            ),
                        )
                    }
                    return@thread
                }
                synchronized(this@RootHostBridge) {
                    if (!current(token)) return@thread
                    authed.incrementAndGet()
                }
                val ack = linkedMapOf<String, Any?>("dshRoot" to 1, "ok" to true)
                if (hello.mac != null) ack["mac"] = hello.mac
                sendMap(ack)
                setTimeout(0)

                while (current(token) && !disconnected.get()) {
                    val line = PhoneBridge.readLine(input, MAX_LINE) ?: break
                    if (line.isBlank()) continue
                    if (!current(token)) break
                    val parsed = try {
                        Json.parse(line) as? Map<*, *>
                    } catch (_: Exception) {
                        null
                    }
                    if (parsed == null) {
                        sendMap(errorReply(null, "invalid", "Malformed JSON request"))
                        continue
                    }
                    val reqId = parsed["id"]
                    val method = parsed["method"] as? String
                    @Suppress("UNCHECKED_CAST")
                    val params = (parsed["params"] as? Map<String, Any?>) ?: emptyMap()
                    if (method.isNullOrBlank()) {
                        sendMap(errorReply(reqId, "invalid", "Missing method"))
                        continue
                    }

                    if (method == "root.cancel") {
                        val targetId = params["id"]?.toString()
                        if (!targetId.isNullOrEmpty()) {
                            inFlight[targetId]?.let { call ->
                                call.cancelled.set(true)
                                call.jobId?.let { jid -> calls.execute { runCatching { backend.cancelJob(jid) } } }
                            }
                        }
                        if (reqId != null) sendMap(resultReply(reqId, mapOf("ok" to true)))
                        continue
                    }

                    if (reqId == null) continue
                    val idKey = reqId.toString()
                    if (!connInFlight.tryAcquire()) {
                        sendMap(errorReply(reqId, "busy", "Too many in-flight root requests"))
                        continue
                    }
                    if (!globalInFlight.tryAcquire()) {
                        connInFlight.release()
                        sendMap(errorReply(reqId, "busy", "Too many in-flight root requests"))
                        continue
                    }
                    val jobId = if (method == "root.exec") UUID.randomUUID().toString() else null
                    val call = InFlight(jobId = jobId)
                    if (inFlight.putIfAbsent(idKey, call) != null) {
                        globalInFlight.release()
                        connInFlight.release()
                        sendMap(errorReply(reqId, "busy", "Duplicate request id"))
                        continue
                    }
                    try {
                        calls.execute {
                            try {
                                val reply = handleRequest(
                                    reqId = reqId,
                                    client = hello.client,
                                    method = method,
                                    params = params,
                                    jobId = jobId,
                                    stillWanted = { current(token) && !disconnected.get() && !call.cancelled.get() },
                                )
                                if (current(token) && !disconnected.get()) {
                                    runCatching { sendMap(reply) }
                                }
                            } finally {
                                inFlight.remove(idKey, call)
                                globalInFlight.release()
                                connInFlight.release()
                            }
                        }
                    } catch (_: Exception) {
                        inFlight.remove(idKey, call)
                        globalInFlight.release()
                        connInFlight.release()
                        sendMap(errorReply(reqId, "busy", "Root bridge worker unavailable"))
                    }
                }
            } catch (_: Exception) {
            } finally {
                disconnected.set(true)
                // Immediately cancel every in-flight operation owned by this client connection.
                for (call in inFlight.values) {
                    call.cancelled.set(true)
                    call.jobId?.let { jid -> calls.execute { runCatching { backend.cancelJob(jid) } } }
                }
                inFlight.clear()
                open -= sock
                runCatching { sock.close() }
                slots.release()
            }
        }
    }

    private fun handleRequest(
        reqId: Any,
        client: String,
        method: String,
        params: Map<String, Any?>,
        jobId: String?,
        stillWanted: () -> Boolean,
    ): Map<String, Any?> {
        if (!backend.isGateUnlocked()) {
            return errorReply(reqId, "rootPluginRequired", "Host root capability is locked")
        }
        if (method == "root.status") {
            return resultReply(reqId, backend.statusPayload())
        }
        if (!backend.isBridgeEnabled()) {
            return errorReply(reqId, "bridgeDisabled", "Root bridge is disabled")
        }
        if (!stillWanted()) {
            return errorReply(reqId, "cancelled", "Request cancelled")
        }
        if (method !in ALLOWED_METHODS) {
            return errorReply(reqId, "invalid", "Unsupported method: $method")
        }

        // Validate arguments and build a human-readable confirmation summary before prompting.
        val validated = try {
            validateAndDescribe(method, params)
        } catch (e: RootFsError) {
            return errorReply(reqId, e.code, e.message)
        } catch (e: RootDaemonException) {
            return errorReply(reqId, e.code, e.message)
        }

        val gateOutcome = enforceApprovalPolicy(client, method, validated.summary, validated.isReadOnly, stillWanted)
        if (gateOutcome != null) {
            backend.recordAudit(client, method, validated.target, gateOutcome.first)
            return errorReply(reqId, gateOutcome.first, gateOutcome.second)
        }

        if (!stillWanted()) {
            backend.recordAudit(client, method, validated.target, "cancelled")
            return errorReply(reqId, "cancelled", "Request cancelled")
        }

        return try {
            val result = when (method) {
                "root.exec" -> {
                    val command = params["command"] as String
                    val timeoutMs = optLong(params, "timeoutMs") ?: RootHostServer.DEFAULT_EXEC_TIMEOUT_MS
                    val cwd = params["cwd"] as? String
                    val maxOutput = optInt(params, "maxOutputBytes") ?: RootHostServer.MAX_EXEC_OUTPUT_BYTES
                    backend.execute(jobId ?: UUID.randomUUID().toString(), command, timeoutMs, cwd, maxOutput, stillWanted)
                }
                else -> {
                    val op = method.removePrefix("root.")
                    backend.fsCall(op, params, stillWanted)
                }
            }
            backend.recordAudit(client, method, validated.target, "ok")
            resultReply(reqId, result)
        } catch (e: RootDaemonException) {
            backend.recordAudit(client, method, validated.target, e.code)
            errorReply(reqId, e.code, e.message)
        } catch (e: RootFsError) {
            backend.recordAudit(client, method, validated.target, e.code)
            errorReply(reqId, e.code, e.message)
        } catch (_: Exception) {
            backend.recordAudit(client, method, validated.target, "unavailable")
            errorReply(reqId, "unavailable", "Root operation failed")
        }
    }

    private fun enforceApprovalPolicy(
        client: String,
        method: String,
        summary: String,
        isReadOnly: Boolean,
        stillWanted: () -> Boolean,
    ): Pair<String, String>? {
        if (backend.isLocked()) return "locked" to "Device is locked"
        val policy = backend.policy()
        val needsPrompt = when (policy) {
            RootApprovalPolicy.ASK_EVERY_TIME -> true
            RootApprovalPolicy.ASK_FOR_WRITES -> !isReadOnly
            RootApprovalPolicy.TIMED_SESSION -> {
                val exp = backend.sessionExpiresAt()
                exp == null || System.currentTimeMillis() >= exp
            }
        }
        if (!needsPrompt) return null
        return when (backend.confirm(client, method, summary, stillWanted)) {
            RootConfirmation.Outcome.ALLOWED -> null
            RootConfirmation.Outcome.LOCKED -> "locked" to "Device is locked"
            RootConfirmation.Outcome.TIMEOUT -> "timeout" to "Confirmation timed out"
            RootConfirmation.Outcome.CANCELLED -> "cancelled" to "Request cancelled"
            RootConfirmation.Outcome.UNAVAILABLE -> "denied" to "Confirmation unavailable"
            RootConfirmation.Outcome.DENIED -> "denied" to "User denied root request"
        }
    }

    private data class ValidatedCall(val target: String, val summary: String, val isReadOnly: Boolean)

    private fun validateAndDescribe(method: String, params: Map<String, Any?>): ValidatedCall = when (method) {
        "root.exec" -> {
            val command = params["command"] as? String ?: throw RootFsError("invalid", "Missing command")
            ShellProtocol.commandError(command)?.let { throw RootFsError("invalid", "Invalid or unsafe command characters") }
            val timeoutMs = optLong(params, "timeoutMs") ?: RootHostServer.DEFAULT_EXEC_TIMEOUT_MS
            if (timeoutMs !in 100L..RootHostServer.MAX_EXEC_TIMEOUT_MS) {
                throw RootFsError("invalid", "timeoutMs out of range")
            }
            val cwd = (params["cwd"] as? String)?.let { RootFsService.requirePath(it) }
            val safeCwd = cwd?.let(::sanitizeDisplay)
            val summary = if (safeCwd != null) "cwd: $safeCwd\n$command" else command
            val target = (if (safeCwd != null) "[$safeCwd] $command" else command).take(120)
            ValidatedCall(target, summary, isReadOnly = false)
        }
        "root.fs.stat", "root.fs.list", "root.fs.read" -> {
            val path = RootFsService.requirePath(params["path"] as? String ?: throw RootFsError("invalid", "Missing path"))
            val safePath = sanitizeDisplay(path)
            ValidatedCall(safePath, "$method $safePath", isReadOnly = true)
        }
        "root.fs.write" -> {
            val path = RootFsService.requirePath(params["path"] as? String ?: throw RootFsError("invalid", "Missing path"))
            val data = (params["data"] ?: params["content"]) as? String ?: throw RootFsError("invalid", "Missing data")
            val encoding = (params["encoding"] as? String) ?: "utf8"
            if (encoding !in setOf("utf8", "base64")) throw RootFsError("invalid", "Unsupported encoding")
            if (".." !in path.split('/') && RootFsService.isBlockedBlockPath(path.trimEnd('/').ifEmpty { "/" })) {
                throw RootFsError("blockedDevice", "Block device writes are prohibited")
            }
            val approxBytes = if (encoding == "base64") (data.length * 3) / 4 else data.toByteArray(Charsets.UTF_8).size
            if (approxBytes > RootFsService.MAX_CHUNK_BYTES + 4) {
                throw RootFsError("payloadTooLarge", "Write exceeds 1 MiB chunk limit")
            }
            val safePath = sanitizeDisplay(path)
            ValidatedCall(safePath, "write ($approxBytes bytes) -> $safePath", isReadOnly = false)
        }
        "root.fs.mkdir", "root.fs.delete", "root.fs.chmod" -> {
            val path = RootFsService.requirePath(params["path"] as? String ?: throw RootFsError("invalid", "Missing path"))
            if (method == "root.fs.delete" && ".." !in path.split('/') &&
                RootFsService.isProtectedDeletePath(path.trimEnd('/').ifEmpty { "/" })
            ) {
                throw RootFsError("protectedPath", "Refusing to delete protected mountpoint")
            }
            if (method == "root.fs.chmod" && RootFsService.parseMode(params["mode"]) == null) {
                throw RootFsError("invalid", "Invalid chmod mode")
            }
            val safePath = sanitizeDisplay(path)
            ValidatedCall(safePath, "$method $safePath", isReadOnly = false)
        }
        "root.fs.rename" -> {
            val from = RootFsService.requirePath((params["path"] ?: params["from"]) as? String ?: throw RootFsError("invalid", "Missing path"))
            val to = RootFsService.requirePath(params["to"] as? String ?: throw RootFsError("invalid", "Missing to"))
            if ((".." !in from.split('/') && RootFsService.isProtectedDeletePath(from.trimEnd('/').ifEmpty { "/" })) ||
                (".." !in to.split('/') && RootFsService.isProtectedDeletePath(to.trimEnd('/').ifEmpty { "/" }))
            ) {
                throw RootFsError("protectedPath", "Refusing to rename protected mountpoint")
            }
            val safeFrom = sanitizeDisplay(from)
            val safeTo = sanitizeDisplay(to)
            ValidatedCall("$safeFrom -> $safeTo", "rename $safeFrom -> $safeTo", isReadOnly = false)
        }
        else -> throw RootFsError("invalid", "Unsupported method")
    }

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

    private fun resultReply(id: Any, result: Map<String, Any?>): Map<String, Any?> =
        linkedMapOf("id" to id, "result" to result)

    private fun errorReply(id: Any?, code: String, message: String): Map<String, Any?> =
        linkedMapOf<String, Any?>().apply {
            if (id != null) put("id", id)
            put("error", linkedMapOf("code" to code, "message" to message))
        }

    internal data class HelloResult(val client: String, val mac: String?)

    companion object {
        const val MAX_CONNECTIONS = 8
        const val MAX_IN_FLIGHT_PER_CONN = 8
        const val MAX_IN_FLIGHT_GLOBAL = 32
        const val HELLO_TIMEOUT_MS = 10_000
        const val MAX_HELLO = 4096
        const val MAX_LINE = 2 * 1024 * 1024

        private val ALLOWED_METHODS = setOf(
            "root.exec",
            "root.fs.stat",
            "root.fs.list",
            "root.fs.read",
            "root.fs.write",
            "root.fs.mkdir",
            "root.fs.delete",
            "root.fs.rename",
            "root.fs.chmod",
        )
        private val random = SecureRandom()

        fun hex(bytes: Int): String {
            val b = ByteArray(bytes)
            random.nextBytes(b)
            return b.joinToString("") { "%02x".format(it) }
        }

        internal fun parseHello(line: String, expectedToken: String): HelloResult? {
            val obj = try {
                Json.parse(line) as? Map<*, *>
            } catch (_: Exception) {
                null
            } ?: return null
            val version = when (val v = obj["dshRoot"]) {
                is Int -> v
                is Long -> v.toInt()
                else -> -1
            }
            if (version != 1) return null
            val got = obj["token"] as? String ?: return null
            if (!MessageDigest.isEqual(got.toByteArray(Charsets.UTF_8), expectedToken.toByteArray(Charsets.UTF_8))) {
                return null
            }
            val rawClient = (obj["client"] as? String)?.trim().orEmpty()
            val cleanClient = rawClient.filter { it.code in 32..126 }.take(64).ifEmpty { "plugin" }
            val challenge = (obj["challenge"] as? String)?.takeIf { it.isNotEmpty() && it.length <= 128 }
            val mac = challenge?.let { hmacSha256Hex(expectedToken, it) }
            return HelloResult(cleanClient, mac)
        }

        /** Escapes control and BiDi/format characters before showing paths in confirmation or audit UI. */
        internal fun sanitizeDisplay(raw: String): String {
            val out = StringBuilder(raw.length)
            var i = 0
            while (i < raw.length) {
                val cp = raw.codePointAt(i)
                val count = Character.charCount(cp)
                val isBidi = cp == 0x061C || cp == 0x200E || cp == 0x200F ||
                    cp in 0x202A..0x202E || cp in 0x2066..0x2069
                val isControl = Character.isISOControl(cp) ||
                    Character.getType(cp) == Character.FORMAT.toInt()
                if (isBidi || isControl) {
                    out.append(String.format(java.util.Locale.ROOT, "\\u%04X", cp))
                } else {
                    out.appendCodePoint(cp)
                }
                i += count
            }
            return out.toString()
        }

        internal fun hmacSha256Hex(secret: String, challenge: String): String {
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
            return mac.doFinal(challenge.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
        }

        private fun defaultMyUid(): Int = try {
            Process.myUid()
        } catch (_: Throwable) {
            -1
        }
    }
}
