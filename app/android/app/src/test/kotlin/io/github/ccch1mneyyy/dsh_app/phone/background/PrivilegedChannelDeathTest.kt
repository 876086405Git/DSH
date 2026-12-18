package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import android.os.IBinder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.lang.reflect.Proxy
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.Assert.*
import org.junit.Test

class PrivilegedChannelDeathTest {
    @Test fun retiringACallQueueDoesNotProveItsBinderProcessIsGone() {
        var processAlive = true
        val binder = Proxy.newProxyInstance(IBinder::class.java.classLoader, arrayOf(IBinder::class.java)) { _, method, _ ->
            when (method.name) {
                "isBinderAlive" -> processAlive
                else -> error("Unexpected IPC: ${method.name}")
            }
        } as IBinder
        val peer = ShizukuChannel(object : IPrivilegedDisplay {
            override fun asBinder() = binder
            override fun execute(request: Bundle): Bundle = error("No display operation expected")
        }, null, 1)
        peer.close()
        assertFalse(peer.alive())
        assertFalse(peer.resourcesGone)
        processAlive = false
        assertTrue(peer.resourcesGone)
    }

    @Test fun rootChannelReportsResourcesGoneOnlyAfterChildProcessExits() {
        val processAlive = AtomicBoolean(true)
        val destroyed = CountDownLatch(1)
        val child = object : Process() {
            override fun getOutputStream(): OutputStream = ByteArrayOutputStream()
            override fun getInputStream(): InputStream = ByteArrayInputStream(ByteArray(0))
            override fun getErrorStream(): InputStream = ByteArrayInputStream(ByteArray(0))
            override fun waitFor(): Int = 0
            override fun exitValue(): Int = if (processAlive.get()) throw IllegalThreadStateException() else 0
            override fun isAlive(): Boolean = processAlive.get()
            override fun destroy() { destroyed.countDown() }
            override fun destroyForcibly(): Process { destroyed.countDown(); return this }
        }
        val process = RootProcess.launch(listOf("synthetic-su")) { child }
        val peer = RootChannel(process, peer = null, supportedBackgroundLimit = 1)
        assertTrue(peer.alive())
        assertFalse(peer.resourcesGone)
        peer.close()
        assertTrue(destroyed.await(2, TimeUnit.SECONDS))
        assertFalse(peer.alive())
        assertFalse(peer.resourcesGone)
        processAlive.set(false)
        assertTrue(peer.resourcesGone)
    }
}
