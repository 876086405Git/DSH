package io.github.ccch1mneyyy.dsh_app.phone.shell

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import io.github.ccch1mneyyy.dsh_app.phone.NotificationGate
import io.github.ccch1mneyyy.dsh_app.phone.background.PrivilegedCommands
import io.github.ccch1mneyyy.dsh_app.phone.background.RootCommands
import io.github.ccch1mneyyy.dsh_app.root.RootHostMain
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class ShellRootBackendTest {
    @Test fun privilegedCommandsGeneralizesMainClassSafely() {
        val shellCmd = RootCommands.appProcessFor(AndroidShellMain::class.java.name, "/data/app/base.apk")
        assertEquals(3, shellCmd.size)
        assertEquals(listOf("su", "-c"), shellCmd.take(2))
        assertEquals(
            "CLASSPATH='/data/app/base.apk' exec /system/bin/app_process /system/bin ${AndroidShellMain::class.java.name}",
            shellCmd[2],
        )

        val hostCmd = RootCommands.appProcessFor(RootHostMain::class.java.name, "/data/app/base.apk", listOf("/data/app/split.apk"))
        assertEquals(
            "CLASSPATH='/data/app/base.apk:/data/app/split.apk' exec /system/bin/app_process /system/bin ${RootHostMain::class.java.name}",
            hostCmd[2],
        )

        try {
            PrivilegedCommands.appProcessFor("bad;rm -rf /", "/data/app/base.apk")
            fail("Expected IllegalArgumentException for unsafe class name")
        } catch (_: IllegalArgumentException) {
        }
    }

    @Test fun statusNeverInvokesSuAndLockedGateRefusesConnect() {
        val ctx = object : ContextWrapper(null) {}
        val unlocked = AtomicBoolean(false)
        val spawns = AtomicInteger(0)
        val backend = ShellRootBackend(
            context = ctx,
            isUnlocked = { unlocked.get() },
            onChanged = {},
            spawn = { spawns.incrementAndGet(); throw IOException("should not spawn") },
            commandProvider = { listOf("su", "-c", "noop") },
        )

        assertEquals(mapOf("available" to false, "connected" to false, "starting" to false), backend.status())
        val lockedConn = backend.connect { true }
        assertNull(lockedConn.link)
        assertEquals("rootPluginRequired", lockedConn.errorCode)
        assertEquals(0, spawns.get())

        unlocked.set(true)
        assertEquals(mapOf("available" to true, "connected" to false, "starting" to false), backend.status())
        assertEquals(0, spawns.get())

        val failedConn = backend.connect { true }
        assertNull(failedConn.link)
        assertEquals("rootStartFailed", failedConn.errorCode)
        assertEquals(1, spawns.get())
    }

    @Test fun rootShellLinkRespectsInitialProbeTimeoutAndDrainsNoisyStderr() {
        val stderrDrained = CountDownLatch(1)
        val destroyed = CountDownLatch(1)
        val noisyStderr = ByteArray(128 * 1024) { 'W'.code.toByte() }
        val hangingProcess = object : Process() {
            private val outStream = ByteArrayOutputStream()
            private val inStream = object : InputStream() {
                override fun read(): Int {
                    Thread.sleep(5_000)
                    return -1
                }
            }
            private val errStream = object : ByteArrayInputStream(noisyStderr) {
                override fun read(b: ByteArray, off: Int, len: Int): Int {
                    val n = super.read(b, off, len)
                    if (n < 0) stderrDrained.countDown()
                    return n
                }
            }
            override fun getOutputStream(): OutputStream = outStream
            override fun getInputStream(): InputStream = inStream
            override fun getErrorStream(): InputStream = errStream
            override fun waitFor(): Int = 0
            override fun exitValue(): Int = 0
            override fun destroy() { destroyed.countDown() }
            override fun destroyForcibly(): Process { destroy(); return this }
            override fun isAlive(): Boolean = destroyed.count > 0
        }

        val ctx = object : ContextWrapper(null) {}
        val backend = ShellRootBackend(
            context = ctx,
            isUnlocked = { true },
            onChanged = {},
            spawn = { hangingProcess },
            initialProbeTimeoutMs = 150L,
            commandProvider = { listOf("su", "-c", "hang") },
        )
        val started = System.nanoTime()
        val conn = backend.connect { true }
        val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started)

        assertNull(conn.link)
        assertEquals("rootTimeout", conn.errorCode)
        assertTrue("Timeout should return boundedly, took ${elapsedMs}ms", elapsedMs < 2_500L)
        assertTrue("Noisy stderr must be drained independently", stderrDrained.await(2, TimeUnit.SECONDS))
        assertTrue("Timed-out root process must be destroyed", destroyed.await(2, TimeUnit.SECONDS))
    }

    @Test fun configureAllowsDisablingRootShellAfterPluginUninstallAndNotificationGateGuardsExtPrefix() {
        val backing = LinkedHashMap<String, Any?>()
        val fakePrefs = object : SharedPreferences {
            override fun getAll(): MutableMap<String, *> = LinkedHashMap(backing)
            override fun getString(key: String, defValue: String?): String? = backing[key] as? String ?: defValue
            @Suppress("UNCHECKED_CAST")
            override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
                (backing[key] as? Set<String>)?.toMutableSet() ?: defValues
            override fun getInt(key: String, defValue: Int): Int = backing[key] as? Int ?: defValue
            override fun getLong(key: String, defValue: Long): Long = backing[key] as? Long ?: defValue
            override fun getFloat(key: String, defValue: Float): Float = backing[key] as? Float ?: defValue
            override fun getBoolean(key: String, defValue: Boolean): Boolean = backing[key] as? Boolean ?: defValue
            override fun contains(key: String): Boolean = backing.containsKey(key)
            override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
                private val updates = LinkedHashMap<String, Any?>()
                override fun putString(key: String, value: String?) = apply { updates[key] = value }
                override fun putStringSet(key: String, values: MutableSet<String>?) = apply { updates[key] = values?.toSet() }
                override fun putInt(key: String, value: Int) = apply { updates[key] = value }
                override fun putLong(key: String, value: Long) = apply { updates[key] = value }
                override fun putFloat(key: String, value: Float) = apply { updates[key] = value }
                override fun putBoolean(key: String, value: Boolean) = apply { updates[key] = value }
                override fun remove(key: String) = apply { updates[key] = null }
                override fun clear() = apply { backing.clear(); updates.clear() }
                override fun commit(): Boolean {
                    for ((k, v) in updates) if (v == null) backing.remove(k) else backing[k] = v
                    return true
                }
                override fun apply() { commit() }
            }
            override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
            override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        }
        val tempFiles = java.nio.file.Files.createTempDirectory("shell-ctrl-test-").toFile()
        val fakeCtx = object : ContextWrapper(null) {
            override fun getApplicationContext(): Context = this
            override fun getFilesDir(): java.io.File = tempFiles
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = fakePrefs
        }
        val unlocked = AtomicBoolean(true)
        try {
            val controller = AndroidShellController(
                context = fakeCtx,
                rootUnlocked = { unlocked.get() },
                refreshRootUnlocked = { unlocked.get() },
                includePlatformBackends = false,
            )

            // Enabling root backend succeeds while plugin is installed.
            val enabledRes = controller.configure(true, "root")
            assertEquals(true, enabledRes["ok"])
            assertEquals(true, enabledRes["enabled"])
            assertEquals("root", enabledRes["backend"])

            // After uninstalling plugin: re-enabling fails, but turning OFF the root shell switch succeeds.
            unlocked.set(false)
            val blockedRes = controller.configure(true, "root")
            assertEquals(false, blockedRes["ok"])
            assertEquals("rootPluginRequired", blockedRes["errorCode"])

            val disableRes = controller.configure(false, "root")
            assertEquals(true, disableRes["ok"])
            assertEquals(false, disableRes["enabled"])
            assertEquals("disabled", disableRes["reasonCode"])

            // NotificationGate must guard ext: session IDs so external agent runs do not open fake chats.
            assertFalse(NotificationGate.isChatSession("ext:claude:42"))
            assertFalse(NotificationGate.isChatSession("ext:"))
            assertFalse(NotificationGate.isChatSession(null))
            assertTrue(NotificationGate.isChatSession("session-123"))
        } finally {
            tempFiles.deleteRecursively()
        }
    }
}
