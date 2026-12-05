package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class MainScreenPublicationsTest {
    @Test fun stopDuringCaptureCannotPublishOrNumberTheOldTreeAfterUnlock() {
        val screens = MainScreenPublications<Any>()
        val captured = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val stale = Any()
        val worker = FutureTask {
            val generation = screens.generation
            captured.countDown()
            check(resume.await(5, TimeUnit.SECONDS))
            screens.publish(generation, stale)
        }
        val thread = Thread(worker).apply { start() }
        try {
            assertTrue(captured.await(5, TimeUnit.SECONDS))
            screens.abort()
            val fresh = Any()
            val freshNative = Any()
            assertTrue(screens.publish(screens.generation, fresh))
            assertTrue(screens.deliver("s2", fresh, freshNative))
            resume.countDown()
            assertFalse(worker.get(5, TimeUnit.SECONDS))
            assertFalse(screens.deliver("s1", stale, Any()))
            assertSame(fresh, screens.latest)
            assertSame(freshNative, screens.returned("s2"))
            assertNull(screens.returned("s1"))
        } finally {
            resume.countDown()
            thread.join(5_000)
        }
    }

    @Test fun abortAfterPublicationRejectsDelayedReceiptAndRetiresPreviouslyDeliveredNativeIds() {
        val screens = MainScreenPublications<Any>()
        val first = Any()
        val second = Any()
        assertTrue(screens.publish(screens.generation, first))
        assertTrue(screens.deliver("s1", first, Any()))
        assertTrue(screens.publish(screens.generation, second))
        screens.abort()
        assertFalse(screens.deliver("s2", second, Any()))
        assertNull(screens.latest)
        assertNull(screens.returned("s1"))
        assertNull(screens.returned("s2"))
    }
}
