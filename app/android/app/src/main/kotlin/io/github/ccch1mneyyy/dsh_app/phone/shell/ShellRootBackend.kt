package io.github.ccch1mneyyy.dsh_app.phone.shell

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.phone.background.RootCommands
import io.github.ccch1mneyyy.dsh_app.phone.background.RootProcess
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Plugin-gated UID 0 shell backend reusing [RootCommands] (`su -c`) and [AndroidShellMain].
 *
 * Uses a 30s initial probe timeout so first-time Magisk / KernelSU / APatch authorization prompts
 * do not time out prematurely, drains stderr independently without exposing raw `su` output, and
 * never invokes `su` from [status].
 */
internal class ShellRootBackend(
    private val context: Context,
    private val isUnlocked: () -> Boolean,
    private val onChanged: () -> Unit,
    private val spawn: (List<String>) -> Process = RootProcess::startSu,
    private val initialProbeTimeoutMs: Long = INITIAL_PROBE_TIMEOUT_MS,
    private val commandProvider: () -> List<String> = {
        val info = context.applicationInfo
        RootCommands.appProcessFor(
            AndroidShellMain::class.java.name,
            info.sourceDir,
            info.splitSourceDirs.orEmpty().toList(),
        )
    },
) {
    private val guard = Any()
    private var generation = 0L
    private var busy = false
    @Volatile private var starting = false
    @Volatile private var channel: ShellLink? = null

    fun status(): Map<String, Any?> {
        val unlocked = runCatching { isUnlocked() }.getOrDefault(false)
        val connected = unlocked && channel?.alive() == true
        return mapOf(
            "available" to unlocked,
            "connected" to connected,
            "starting" to (unlocked && starting),
        )
    }

    fun connect(wanted: () -> Boolean): ShellConnection {
        if (!runCatching { isUnlocked() }.getOrDefault(false)) {
            disconnect()
            return ShellConnection(errorCode = "rootPluginRequired")
        }
        channel?.takeIf { it.alive() && it.uid == 0 && wanted() }?.let { return ShellConnection(it) }
        val ticket = synchronized(guard) {
            if (busy) return ShellConnection(errorCode = "busy")
            busy = true
            starting = true
            generation
        }
        onChanged()
        var candidate: ShellLink? = null
        var published = false
        return try {
            if (!valid(ticket) || !wanted()) return ShellConnection(errorCode = "rootCancelled")
            if (!runCatching { isUnlocked() }.getOrDefault(false)) return ShellConnection(errorCode = "rootPluginRequired")
            synchronized(guard) {
                channel?.close()
                channel = null
            }
            val command = commandProvider()
            val process = try {
                spawn(command)
            } catch (_: Exception) {
                return ShellConnection(errorCode = "rootStartFailed")
            }
            candidate = ShellLink.root(process, initialProbeTimeoutMs)
            val probed = try {
                candidate.probe()
            } catch (e: IOException) {
                return ShellConnection(
                    errorCode = when (e.message) {
                        "rootTimeout" -> "rootTimeout"
                        "rootCancelled" -> "rootCancelled"
                        else -> "rootStartFailed"
                    },
                )
            }
            if (!probed || candidate.uid != 0) {
                return ShellConnection(errorCode = "identityChanged")
            }
            if (!runCatching { isUnlocked() }.getOrDefault(false)) {
                return ShellConnection(errorCode = "rootPluginRequired")
            }
            synchronized(guard) {
                if (!valid(ticket) || !wanted()) return ShellConnection(errorCode = "rootCancelled")
                channel = candidate
                published = true
            }
            ShellConnection(candidate)
        } catch (_: Exception) {
            ShellConnection(errorCode = "connectFailed")
        } finally {
            if (!published) candidate?.close()
            synchronized(guard) {
                busy = false
                starting = false
            }
            onChanged()
        }
    }

    fun disconnect() {
        val old = synchronized(guard) {
            ++generation
            channel.also { channel = null }
        }
        old?.close()
        onChanged()
    }

    private fun valid(ticket: Long): Boolean = synchronized(guard) { generation == ticket }

    companion object {
        const val INITIAL_PROBE_TIMEOUT_MS = 30_000L
    }
}
