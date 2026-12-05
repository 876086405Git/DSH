package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import android.os.IBinder
import java.lang.reflect.Proxy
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
}
