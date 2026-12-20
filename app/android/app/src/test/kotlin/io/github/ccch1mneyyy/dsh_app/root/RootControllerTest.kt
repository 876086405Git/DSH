package io.github.ccch1mneyyy.dsh_app.root

import android.content.ContextWrapper
import android.content.SharedPreferences
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.util.ArrayDeque
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class RootControllerTest {
    private class InMemorySharedPreferences : SharedPreferences {
        private val data = LinkedHashMap<String, Any?>()

        @Synchronized override fun getAll(): MutableMap<String, *> = LinkedHashMap(data)
        @Synchronized override fun getString(key: String, defValue: String?): String? = data[key] as? String ?: defValue
        @Suppress("UNCHECKED_CAST")
        @Synchronized override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            (data[key] as? Set<String>)?.toMutableSet() ?: defValues
        @Synchronized override fun getInt(key: String, defValue: Int): Int = data[key] as? Int ?: defValue
        @Synchronized override fun getLong(key: String, defValue: Long): Long = data[key] as? Long ?: defValue
        @Synchronized override fun getFloat(key: String, defValue: Float): Float = data[key] as? Float ?: defValue
        @Synchronized override fun getBoolean(key: String, defValue: Boolean): Boolean = data[key] as? Boolean ?: defValue
        @Synchronized override fun contains(key: String): Boolean = data.containsKey(key)

        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            private val pending = LinkedHashMap<String, Any?>()
            private val removed = LinkedHashSet<String>()
            private var clearAll = false

            override fun putString(key: String, value: String?) = apply { pending[key] = value; removed.remove(key) }
            override fun putStringSet(key: String, values: MutableSet<String>?) = apply {
                pending[key] = values?.toSet()
                removed.remove(key)
            }
            override fun putInt(key: String, value: Int) = apply { pending[key] = value; removed.remove(key) }
            override fun putLong(key: String, value: Long) = apply { pending[key] = value; removed.remove(key) }
            override fun putFloat(key: String, value: Float) = apply { pending[key] = value; removed.remove(key) }
            override fun putBoolean(key: String, value: Boolean) = apply { pending[key] = value; removed.remove(key) }
            override fun remove(key: String) = apply { pending.remove(key); removed.add(key) }
            override fun clear() = apply { clearAll = true; pending.clear(); removed.clear() }
            override fun commit(): Boolean {
                synchronized(this@InMemorySharedPreferences) {
                    if (clearAll) data.clear()
                    for (k in removed) data.remove(k)
                    for ((k, v) in pending) {
                        if (v == null) data.remove(k) else data[k] = v
                    }
                }
                return true
            }
            override fun apply() {
                commit()
            }
        }

        override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    }

    private class BytePipe {
        private val lock = Object()
        private val queue = ArrayDeque<Byte>()
        private var closed = false

        val output: OutputStream = object : OutputStream() {
            override fun write(b: Int) {
                synchronized(lock) {
                    if (closed) throw java.io.IOException("closed")
                    queue.addLast(b.toByte())
                    lock.notifyAll()
                }
            }
            override fun write(b: ByteArray, off: Int, len: Int) {
                synchronized(lock) {
                    if (closed) throw java.io.IOException("closed")
                    for (i in off until off + len) queue.addLast(b[i])
                    lock.notifyAll()
                }
            }
            override fun close() {
                synchronized(lock) {
                    closed = true
                    lock.notifyAll()
                }
            }
        }

        val input: InputStream = object : InputStream() {
            override fun read(): Int {
                synchronized(lock) {
                    while (queue.isEmpty() && !closed) lock.wait()
                    if (queue.isEmpty()) return -1
                    return queue.removeFirst().toInt() and 0xff
                }
            }
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (len == 0) return 0
                synchronized(lock) {
                    while (queue.isEmpty() && !closed) lock.wait()
                    if (queue.isEmpty()) return -1
                    var n = 0
                    while (n < len && queue.isNotEmpty()) {
                        b[off + n] = queue.removeFirst()
                        n++
                    }
                    return n
                }
            }
            override fun close() {
                synchronized(lock) {
                    closed = true
                    lock.notifyAll()
                }
            }
        }
    }

    private fun fakeUidZeroDaemonProcess(): Process {
        val toHost = BytePipe()
        val fromHost = BytePipe()
        val destroyed = AtomicBoolean(false)
        val err = ByteArrayInputStream(ByteArray(0))
        Thread({
            try {
                fromHost.output.write(RootWire.magic)
                fromHost.output.flush()
                while (!destroyed.get()) {
                    val req = RootWire.readMap(toHost.input) ?: break
                    val op = req["op"] as? String
                    if (op == "probe") {
                        RootWire.writeMap(
                            fromHost.output,
                            mapOf(
                                "ok" to true,
                                "revision" to RootHostServer.REVISION,
                                "instance" to "inst-test-1",
                                "uid" to 0,
                            ),
                        )
                    } else if (op == "destroy") {
                        RootWire.writeMap(fromHost.output, mapOf("ok" to true))
                        break
                    }
                }
            } catch (_: Exception) {
            } finally {
                runCatching { fromHost.output.close() }
            }
        }, "fake-root-host-daemon").apply { isDaemon = true; start() }
        return object : Process() {
            override fun getOutputStream(): OutputStream = toHost.output
            override fun getInputStream(): InputStream = fromHost.input
            override fun getErrorStream(): InputStream = err
            override fun waitFor(): Int = 0
            override fun exitValue(): Int = 0
            override fun destroy() {
                destroyed.set(true)
                runCatching { toHost.output.close() }
                runCatching { fromHost.output.close() }
            }
            override fun destroyForcibly(): Process { destroy(); return this }
            override fun isAlive(): Boolean = !destroyed.get()
        }
    }

    private fun installSamplePlugin(rootfs: File, enabled: Boolean = true) {
        val pkg = "sample-root-ext"
        val web = File(rootfs, "root/.dsh/profiles/web").apply { mkdirs() }
        val bundles = if (enabled) """["$pkg"]""" else """["@deepseek-ai/dsh-base"]"""
        val deps = if (enabled) """{"$pkg":"0.1.0"}""" else "{}"
        File(web, "package.json").writeText("""{"name":"web","dsh":{"profile":{"bundles":$bundles}},"dependencies":$deps}""")
        if (enabled) {
            val mod = File(web, "node_modules/$pkg").apply { mkdirs() }
            File(mod, "package.json").writeText(
                """{"name":"$pkg","version":"0.1.0","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"root"}]}}}""",
            )
        }
    }

    @Test fun authorizeEnablesAndPersistsBridgeAndRevokeAllPreventsSilentRestart() {
        val rootfs = Files.createTempDirectory("root-ctrl-test-").toFile()
        val ctx = object : ContextWrapper(null) {}
        val prefs = InMemorySharedPreferences()
        val fakeEpoch = AtomicInteger(1)
        installSamplePlugin(rootfs, enabled = true)
        val gate = RootAccessGate(
            rootfsProvider = { rootfs },
            statProvider = { f ->
                if (!f.exists()) null
                else RootAccessGate.FileFingerprint(1L, f.path.hashCode().toLong(), fakeEpoch.get().toLong(), 0L, f.length())
            },
        )
        val daemon = RootHostDaemon(
            context = ctx,
            spawn = { fakeUidZeroDaemonProcess() },
            commandProvider = { listOf("su", "-c", "fake") },
        )
        val controller = RootController(
            app = ctx,
            prefs = prefs,
            gate = gate,
            daemon = daemon,
            postMain = { r -> r.run(); true },
            enableAbstractSocket = false,
            registerLifecycle = false,
        )

        try {
            controller.prepareLaunch(rootfs, safe = false) {}
            val before = controller.status()
            assertEquals(true, before["unlocked"])
            assertEquals(false, before["bridgeEnabled"])
            assertEquals(false, before["bridgeListening"])
            assertFalse(RootGuest.guestFile(rootfs, RootGuest.CONFIG).exists())

            // Primary entry point: authorize() enables & persists bridgeEnabled and starts bridge + bridge.json.
            val auth = controller.authorize()
            assertEquals(true, auth["ok"])
            assertEquals(0, auth["uid"])
            val afterAuth = controller.status()
            assertEquals(true, afterAuth["authorized"])
            assertEquals(true, afterAuth["bridgeEnabled"])
            assertEquals(true, afterAuth["bridgeListening"])
            assertTrue(prefs.getBoolean(RootController.K_BRIDGE_ENABLED, false))
            assertTrue(RootGuest.guestFile(rootfs, RootGuest.CONFIG).isFile)

            // Persist a less restrictive policy, then revokeAll() must clear both bridgeEnabled and policy.
            val pol = controller.setPolicy("askForWrites")
            assertEquals(true, pol["ok"])
            assertEquals("askForWrites", prefs.getString(RootController.K_POLICY, null))

            controller.revokeAll()
            val afterRevoke = controller.status()
            assertEquals(false, afterRevoke["authorized"])
            assertEquals(false, afterRevoke["bridgeEnabled"])
            assertEquals(false, afterRevoke["bridgeListening"])
            assertEquals("askEveryTime", afterRevoke["policy"])
            assertFalse(prefs.contains(RootController.K_BRIDGE_ENABLED))
            assertFalse(prefs.contains(RootController.K_POLICY))
            assertFalse(RootGuest.guestFile(rootfs, RootGuest.CONFIG).exists())

            // Returning to foreground (refreshGate) must NOT silently restart the bridge.
            val afterRefresh = controller.refreshGate()
            assertEquals(true, afterRefresh["unlocked"])
            assertEquals(false, afterRefresh["bridgeEnabled"])
            assertEquals(false, afterRefresh["bridgeListening"])
            assertFalse(RootGuest.guestFile(rootfs, RootGuest.CONFIG).exists())

            // Re-enabling then uninstalling plugin triggers cascadeRevoke clearing persisted state.
            assertEquals(true, controller.authorize()["ok"])
            assertEquals(true, controller.setPolicy("askForWrites")["ok"])
            val revokedLatch = CountDownLatch(1)
            gate.addRevocationListener { _, _ -> revokedLatch.countDown() }
            installSamplePlugin(rootfs, enabled = false)
            fakeEpoch.incrementAndGet()
            assertFalse(controller.refreshGate()["unlocked"] as Boolean)
            assertTrue(revokedLatch.await(3, TimeUnit.SECONDS))
            // Wait briefly for RootController's own revocation listener (registered first on same reaper) to finish.
            val deadline = System.currentTimeMillis() + 2_000L
            while (prefs.contains(RootController.K_BRIDGE_ENABLED) && System.currentTimeMillis() < deadline) {
                Thread.sleep(20)
            }
            assertFalse(prefs.contains(RootController.K_BRIDGE_ENABLED))
            assertFalse(prefs.contains(RootController.K_POLICY))

            // Reinstalling plugin must start cleanly with bridge disabled and askEveryTime policy.
            installSamplePlugin(rootfs, enabled = true)
            fakeEpoch.incrementAndGet()
            val afterReinstall = controller.refreshGate()
            assertEquals(true, afterReinstall["unlocked"])
            assertEquals(false, afterReinstall["bridgeEnabled"])
            assertEquals(false, afterReinstall["bridgeListening"])
            assertEquals("askEveryTime", afterReinstall["policy"])
        } finally {
            controller.shutdownForTest()
            gate.close()
            rootfs.deleteRecursively()
        }
    }
}
