package io.github.ccch1mneyyy.dsh_app.update.privileged

import io.github.ccch1mneyyy.dsh_app.phone.background.RootProcess
import io.github.ccch1mneyyy.dsh_app.root.RootAccessGate
import java.io.ByteArrayOutputStream
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Plugin-gated Root transport for [PrivilegedSelfUpdater].
 *
 * Uses `su -c` strictly with fixed `id -u` and [SelfUpdatePolicy.installArgv]. Never sets
 * `redirectErrorStream(true)`: stderr is drained independently so root-manager banners never
 * corrupt `cmd package install`'s stdout `Success` / `Failure [...]` receipt.
 */
internal class SelfUpdateRoot private constructor(
    private val isUnlocked: () -> Boolean,
    private val spawn: (List<String>) -> Process,
    private val initialProbeTimeoutMs: Long,
    private val gate: RootAccessGate?,
) : SelfUpdateTransport {
    private val closed = AtomicBoolean(false)
    private val worker = Executors.newSingleThreadExecutor { task ->
        Thread(task, "dsh-update-root").apply { isDaemon = true }
    }
    @Volatile private var activeProcess: Process? = null
    private val revocationListener = RootAccessGate.RevocationListener { _, _ -> close() }
    override var uid: Int = -1
        private set

    init {
        activeTransports.add(this)
        gate?.addRevocationListener(revocationListener)
    }

    override fun verifyIdentity() {
        verifyIdentityWithTimeout(REVERIFY_TIMEOUT_MS)
    }

    private fun verifyIdentityWithTimeout(timeoutMs: Long) {
        if (closed.get()) throw SelfUpdateException("transportLost")
        if (!runCatching { isUnlocked() }.getOrDefault(false)) throw SelfUpdateException("rootPluginRequired")
        try {
            val actual = timed(timeoutMs) {
                val process = spawn(PROBE_COMMAND)
                activeProcess = process
                if (closed.get()) {
                    destroy(process)
                    throw SelfUpdateException("transportLost")
                }
                drainStderr(process, "dsh-update-root-probe-err")
                try {
                    if (closed.get()) throw SelfUpdateException("transportLost")
                    val bytes = ByteArrayOutputStream()
                    val input = process.inputStream.buffered()
                    while (true) {
                        val b = input.read()
                        if (b < 0 || b == '\n'.code) break
                        if (bytes.size() >= 64 || b > 127) throw SelfUpdateException("identityChanged")
                        bytes.write(b)
                    }
                    val parsed = bytes.toString("US-ASCII").trim().toIntOrNull()
                        ?: throw SelfUpdateException("identityChanged")
                    if (!process.waitFor(2, TimeUnit.SECONDS) || process.exitValue() != 0) {
                        throw SelfUpdateException("connectFailed")
                    }
                    parsed
                } finally {
                    destroy(process)
                    activeProcess = null
                }
            }
            SelfUpdatePolicy.requireIdentity("root", actual)
            if (uid != -1 && uid != actual) throw SelfUpdateException("identityChanged")
            uid = actual
        } catch (error: Exception) {
            if (error is InterruptedException) Thread.currentThread().interrupt()
            if (!runCatching { isUnlocked() }.getOrDefault(false)) {
                throw SelfUpdateException("rootPluginRequired")
            }
            val cause = error.cause
            throw when {
                error is SelfUpdateException -> error
                cause is SelfUpdateException -> cause
                else -> SelfUpdateException("connectFailed")
            }
        }
    }

    override fun install(prepared: PreparedSelfUpdate, userId: Int, requestId: String): SelfUpdateReceipt =
        installStream(prepared.snapshot.input(), prepared.snapshot.size, prepared.sha256, userId)

    internal fun installStream(apk: java.io.InputStream, size: Long, sha256: String, userId: Int): SelfUpdateReceipt {
        if (closed.get()) return SelfUpdatePolicy.unknown()
        if (!runCatching { isUnlocked() }.getOrDefault(false)) throw SelfUpdateException("rootPluginRequired")
        val command = SelfUpdatePolicy.rootInstallCommand(userId, size)
        return try {
            timed(SelfUpdatePolicy.INSTALL_TIMEOUT_MS + 2_000L) {
                val process = spawn(command)
                activeProcess = process
                if (closed.get()) {
                    destroy(process)
                    throw SelfUpdateException("transportLost")
                }
                drainStderr(process, "dsh-update-root-install-err")
                try {
                    if (closed.get()) throw SelfUpdateException("transportLost")
                    SelfUpdateStreams.exchange(
                        apk = apk,
                        size = size,
                        sha256 = sha256,
                        input = process.inputStream,
                        output = process.outputStream,
                        exitCode = { if (process.waitFor(5, TimeUnit.SECONDS)) process.exitValue() else null },
                        endAtAdbResultLine = false,
                        close = { destroy(process) },
                    )
                } finally {
                    destroy(process)
                    activeProcess = null
                }
            }
        } catch (error: Exception) {
            if (error is InterruptedException) Thread.currentThread().interrupt()
            SelfUpdatePolicy.unknown()
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        activeTransports.remove(this)
        gate?.removeRevocationListener(revocationListener)
        worker.shutdownNow()
        val proc = activeProcess
        activeProcess = null
        if (proc != null) {
            thread(isDaemon = true, name = "dsh-update-root-close") {
                destroy(proc)
            }
        }
    }

    private fun <T> timed(timeoutMs: Long, action: () -> T): T {
        if (closed.get()) throw SelfUpdateException("transportLost")
        val future = worker.submit<T> { action() }
        return try {
            future.get(timeoutMs.coerceAtLeast(1L), TimeUnit.MILLISECONDS)
        } catch (error: Exception) {
            future.cancel(true)
            close()
            if (error is InterruptedException) Thread.currentThread().interrupt()
            throw error
        }
    }

    private fun drainStderr(process: Process, name: String) {
        thread(isDaemon = true, name = name) {
            runCatching {
                val err = process.errorStream
                val buf = ByteArray(4096)
                while (err.read(buf) >= 0) {
                }
            }
        }
    }

    private fun destroy(process: Process) {
        runCatching { process.outputStream.close() }
        runCatching { process.destroyForcibly() }
        runCatching { process.inputStream.close() }
        runCatching { process.errorStream.close() }
    }

    companion object {
        const val INITIAL_PROBE_TIMEOUT_MS = 30_000L
        private const val REVERIFY_TIMEOUT_MS = 5_000L
        internal val PROBE_COMMAND = listOf("su", "-c", "exec /system/bin/id -u")
        private val activeTransports = CopyOnWriteArraySet<SelfUpdateRoot>()

        /** Immediately tears down any in-flight or open root self-update transport (e.g. plugin uninstall). */
        fun revokeAll() {
            for (transport in activeTransports) {
                runCatching { transport.close() }
            }
        }

        fun connect(
            isUnlocked: () -> Boolean,
            spawn: (List<String>) -> Process = RootProcess::startSu,
            initialProbeTimeoutMs: Long = INITIAL_PROBE_TIMEOUT_MS,
            gate: RootAccessGate? = null,
        ): SelfUpdateRoot {
            if (!runCatching { isUnlocked() }.getOrDefault(false)) {
                throw SelfUpdateException("rootPluginRequired")
            }
            val transport = SelfUpdateRoot(isUnlocked, spawn, initialProbeTimeoutMs, gate)
            try {
                transport.verifyIdentityWithTimeout(initialProbeTimeoutMs)
                return transport
            } catch (error: Exception) {
                transport.close()
                if (error is InterruptedException) Thread.currentThread().interrupt()
                throw if (error is SelfUpdateException) error else SelfUpdateException("connectFailed")
            }
        }
    }
}
