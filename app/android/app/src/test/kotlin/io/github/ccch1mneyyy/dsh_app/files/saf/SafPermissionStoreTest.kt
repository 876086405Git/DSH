package io.github.ccch1mneyyy.dsh_app.files.saf

import java.util.concurrent.Executors
import org.junit.Assert.*
import org.junit.Test

class SafPermissionStoreTest {
    @Test fun modesExpireAtSixtySecondsAndReplacementRefreshesTheDeadline() {
        var now = 100L
        val store = SafPermissionStore(clock = { now })
        store.remember("/usr/lib/libc.so.6", 0x81ed)
        now += 59_999
        assertEquals(0x1ed, store.mode("/usr/lib/libc.so.6"))
        now++
        assertNull(store.mode("/usr/lib/libc.so.6"))
        store.remember("/root/private", 0x180)
        now += 40_000
        store.remember("/root/private", 0x1c0)
        now += 40_000
        assertEquals(0x1c0, store.mode("/root/private"))
        now += 20_000
        assertNull(store.mode("/root/private"))
    }

    @Test fun capacityEvictsOldestRecordAndClockRollbackExpiresHistory() {
        var now = 1L
        val store = SafPermissionStore(capacity = 2, clock = { now })
        store.remember("/a", 0x1ed)
        now++
        store.remember("/b", 0x180)
        store.remember("/c", 0x1a4)
        assertNull(store.mode("/a"))
        assertEquals(2, store.size())
        now--
        assertNull(store.mode("/b"))
        assertEquals(0, store.size())
    }

    @Test fun concurrentDeletesAndReplacementsKeepTheCapacityBound() {
        val store = SafPermissionStore(capacity = 32)
        val executor = Executors.newFixedThreadPool(4)
        try {
            (0..7).map { worker -> executor.submit {
                repeat(200) { index ->
                    val path = "/$worker/$index"
                    store.remember(path, 0x180)
                    store.mode(path)?.let { assertEquals(0x180, it) }
                }
            } }.forEach { it.get() }
            assertEquals(32, store.size())
        } finally { executor.shutdownNow() }
    }
}
