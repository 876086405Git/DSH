package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundDisplayTest {

    @Test fun confirmedPeerLossStillDrainsTheOriginalDriverAndRetiresItsThread() {
        val display = withLastElement()
        val peer = object : PrivilegedChannel {
            override val backgroundLimit = 0
            override val resourcesGone = true
            override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle = error("dead peer")
            override fun alive() = false
            override fun close() {}
        }
        @Suppress("UNCHECKED_CAST")
        val io = BackgroundDisplay::class.java.getDeclaredField("resourceIo")
            .apply { isAccessible = true }.get(display) as BackgroundDisplayIo<PrivilegedChannel>
        val lane = io.call {
            io.startResource(peer, { commit -> commit() }) { true }
            Thread.currentThread()
        }
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val caller = Executors.newSingleThreadExecutor()
        try {
            val active = caller.submit { io.call { entered.countDown(); check(resume.await(5, TimeUnit.SECONDS)) } }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            display.seal()
            assertFalse(display.release())
            assertTrue(lane.isAlive)
            resume.countDown()
            active.get(5, TimeUnit.SECONDS)
            assertTrue(display.release())
            assertNull(display.target("b7", 1))
            lane.join(5000)
            assertFalse(lane.isAlive)
            assertTrue(display.release())
        } finally { resume.countDown(); caller.shutdownNow() }
    }

    @Test fun inputWaitingForChannelCapacityIsFencedByPauseStopAndSealAtAdmission() {
        val display = BackgroundDisplay(
            mayUse = { true },
            admitUse = { action -> action(); true },
            channelProvider = { error("the test owns the actual channel admission") },
        )
        val peer = object : PrivilegedChannel {
            override val backgroundLimit = 1
            override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle = error("not used")
            override fun alive() = true
            override fun close() {}
        }
        @Suppress("UNCHECKED_CAST")
        val io = BackgroundDisplay::class.java.getDeclaredField("resourceIo")
            .apply { isAccessible = true }.get(display) as BackgroundDisplayIo<PrivilegedChannel>
        io.call { io.startResource(peer, { commit -> commit() }) { true } } // The opened resource's pin.
        val calls = PrivilegedCalls(); val sent = AtomicInteger(); val running = AtomicBoolean(true)
        val pool = Executors.newCachedThreadPool()
        // Another channel use (e.g. a shared-channel grant) holds the only slot while this input queues.
        fun queued(meanwhile: () -> Unit): Future<String?> {
            val holding = CountDownLatch(1); val release = CountDownLatch(1); val waiting = CountDownLatch(1)
            pool.submit { calls.execute { holding.countDown(); release.await() } }
            assertTrue(holding.await(3, TimeUnit.SECONDS))
            val input = pool.submit<String?> {
                display.dispatch({ running.get() }) { beforeSend ->
                    waiting.countDown()
                    calls.execute(beforeSend = beforeSend) { sent.incrementAndGet(); "reply" }
                }
            }
            assertTrue(waiting.await(3, TimeUnit.SECONDS)); meanwhile(); release.countDown()
            return input
        }
        try {
            assertEquals("reply", queued {}.get(3, TimeUnit.SECONDS)); assertEquals(1, sent.get())
            // Paused or stopped after the IO body's own check: nothing is sent, reported as not allowed.
            assertNull(queued { running.set(false) }.get(3, TimeUnit.SECONDS)); running.set(true)
            // Sealed after the IO body's own check: the resource refuses before any transport write.
            val sealed = assertThrows(ExecutionException::class.java) { queued { display.seal() }.get(3, TimeUnit.SECONDS) }
            assertTrue(sealed.cause is IllegalStateException)
            assertEquals(1, sent.get()); assertEquals("next", calls.execute { "next" })
        } finally { calls.retire(); pool.shutdownNow() }
    }

    @Test fun aFailedObservationReportsItsReasonAndInvalidatesOldElementNumbers() {
        for (code in listOf("treeUnavailable", "displayTargetChanged", "displayMissing", "systemOperationDenied")) {
            val display = withLastElement()
            assertNotNull(display.target("b7", 1))

            val failure = assertThrows(IllegalStateException::class.java) {
                display.requireObservation(false, code, null)
            }

            assertEquals(Reasons.of(code), failure.message)
            assertNull(display.target("b7", 1))
            assertNull(display.target("b8", 1))
        }
    }

    @Test fun aFailedObservationPreservesTheExistingExceptionTypeDetail() {
        val display = withLastElement()

        val failure = assertThrows(IllegalStateException::class.java) {
            display.requireObservation(false, "deviceUnavailable", "IllegalAccessException")
        }

        assertEquals(Reasons.of("deviceUnavailable", "IllegalAccessException"), failure.message)
        assertNull(display.target("b7", 1))
    }

    @Test fun aSuccessfulObservationMayProceedToDecodeItsSnapshot() {
        val display = withLastElement()

        display.requireObservation(true, null, null)

        // The decoder, not this response guard, replaces successful snapshots.
        assertNotNull(display.target("b7", 1))
    }

    @Test fun unnumberedScrollRejectsAnOldOrInvalidatedSnapshotBeforeOpeningAChannel() {
        val display = withLastElement()
        BackgroundDisplay::class.java.getDeclaredField("currentTarget").apply {
            isAccessible = true
            set(display, PhoneAppIdentity("example.opened", 10123))
        }
        fun assertStale(screenId: String) {
            val result = display.perform(PhoneAction.Scroll(screenId, null, PhoneAction.Direction.DOWN))
            assertFalse(result.ok)
            assertEquals(Reasons.of("staleSnapshot"), result.message)
            org.junit.Assert.assertTrue(result.staleSnapshot)
        }
        assertStale("b6")
        assertThrows(IllegalStateException::class.java) {
            display.requireObservation(false, "treeUnavailable", null)
        }
        assertStale("b7")
    }

    @Test fun internalCollectionScrollOnTheHostNeverReachesTheChannel() {
        val installed = "${SafetyRules.OWN_PACKAGE}.side"
        for (pkg in listOf(SafetyRules.OWN_PACKAGE, installed)) {
            val display = withLastElement(pkg, installed)
            @Suppress("UNCHECKED_CAST")
            val collecting = BackgroundDisplay::class.java.getDeclaredField("collecting")
                .apply { isAccessible = true }.get(display) as ThreadLocal<Boolean>
            collecting.set(true)
            try {
                val scroll = PhoneAction.Scroll("b7", null, PhoneAction.Direction.DOWN)
                val result = display.perform(scroll)
                assertFalse(result.ok)
                assertTrue(result.stoppedBeforeWrite)
                assertEquals(SafetyRules.OWN_APP_NO_PAGING, result.message)
                assertEquals(PhoneTasks.STOPPED_MESSAGE, display.perform(scroll) { false }.message)
                assertTrue(display.perform(scroll.copy(screenId = "b6")).staleSnapshot)
            } finally { collecting.remove() }
        }
    }

    @Test fun collectRejectsAnOldOrInvalidatedScreenBeforeItsFirstObservation() {
        val display = withLastElement()
        BackgroundDisplay::class.java.getDeclaredField("currentTarget").apply {
            isAccessible = true
            set(display, PhoneAppIdentity("example.opened", 10123))
        }
        fun assertStale(id: String) {
            val error = assertThrows(IllegalStateException::class.java) {
                display.collect(id, 1, 2, null)
            }
            assertEquals(Reasons.of("staleSnapshot"), error.message)
        }
        assertStale("b6")
        assertNotNull(display.target("b7", 1))
        assertThrows(IllegalStateException::class.java) {
            display.requireObservation(false, "treeUnavailable", null)
        }
        assertStale("b7")
    }

    @Test fun aNativeInvocationReferenceSurvivesCacheTurnoverButCannotBeRenewedOrReopened() {
        val display = withLastElement()
        setNativeScreens(display, "b2", "b1")
        var open = true
        val reference = checkNotNull(display.nativeReference("b1") { open })
        setNativeScreens(display, "b4", "b3")
        assertNull(display.target("b1", 1))
        display.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
            assertNotNull(display.target("b1", 1))
            assertNull(display.nativeReference("b1") { true })
        }
        // An inactive supplied reference cannot fall back to an ordinary resident id.
        setNativeScreens(display, "b1")
        open = false
        assertNotNull(display.target("b1", 1))
        display.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
            assertNull(display.target("b1", 1))
            assertNull(display.runtimeFrame("b1"))
        }
    }

    @Test fun anInvalidatedNativeReferenceDoesNotReviveWhenTheSameIdReturns() {
        val display = withLastElement()
        setNativeScreens(display, "b7")
        val reference = checkNotNull(display.nativeReference("b7") { true })
        assertThrows(IllegalStateException::class.java) { display.requireObservation(false, "treeUnavailable", null) }
        setNativeScreens(display, "b7")
        assertNotNull(display.nativeReference("b7") { true })
        display.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
            assertNull(display.target("b7", 1))
        }
    }

    @Test fun aNativeReferenceFromAnotherDriverCannotUseItsSameNumberedScreen() {
        val first = withLastElement()
        val second = withLastElement()
        setNativeScreens(first, "b7")
        setNativeScreens(second, "b7")
        val reference = checkNotNull(first.nativeReference("b7") { true })
        second.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
            assertNull(second.target("b7", 1))
            assertNull(second.runtimeFrame("b7"))
        }
        assertNotNull(second.target("b7", 1))
    }

    @Test fun aNumberedLookupKeepsItsScreenWhileANewerScreenTakesItsRowNumber() {
        val display = withLastElement()
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        // Hold the lookup after it has selected the retained screen, before it reads row 1.
        val original = object : AbstractList<Element>() {
            override val size = 1
            override fun get(index: Int): Element {
                require(index == 0)
                entered.countDown()
                check(resume.await(5, TimeUnit.SECONDS))
                return Element(1, "按钮", "original", Region.MIDDLE)
            }
        }
        setNativeScreens(display, "b7", rows = { original })
        val pool = Executors.newSingleThreadExecutor()
        try {
            val lookup = pool.submit<String?> { display.target("b7", 1)?.label }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            setNativeScreens(display, "b8", "b7", rows = { id ->
                listOf(Element(1, "按钮", if (id == "b8") "replacement" else "original", Region.MIDDLE))
            })
            resume.countDown()
            assertEquals("original", lookup.get(5, TimeUnit.SECONDS))
            assertEquals("replacement", display.target("b8", 1)?.label)
            assertEquals("original", display.target("b7", 1)?.label)
        } finally { resume.countDown(); pool.shutdownNow() }
    }

    /** Seed already-published native facts; these cases exercise real lookup/revocation, not Bundle decoding. */
    private fun setNativeScreens(display: BackgroundDisplay, vararg ids: String, packageName: String = "example.opened",
                                 rows: (String) -> List<Element> = { listOf(Element(1, "按钮", "确定", Region.MIDDLE,
                                     packageName = packageName)) }) {
        val app = PhoneAppIdentity(packageName, 10123)
        val fact = BackgroundRuntime.Fact(Element(1, "按钮", "确定", Region.MIDDLE, packageName = app.packageName),
            clickable = true, longClickable = false, focused = false)
        val frames = ids.map { id -> BackgroundRuntime.frame(ScreenSnapshot(id, "screen $id", null, app.packageName),
            listOf(fact), complete = true, hidden = 0, portrait = true, keyboardUp = false) }
        fun set(name: String, value: Any?) = BackgroundDisplay::class.java.getDeclaredField(name).apply {
            isAccessible = true
            set(display, value)
        }
        fun constructor(name: String) = BackgroundDisplay::class.java.declaredClasses.single { it.simpleName == name }
            .declaredConstructors.single().apply { isAccessible = true }
        val native = constructor("NativeScreen")
        val elements = ids.map(rows)
        set("numberedScreens", frames.mapIndexed { i, frame -> native.newInstance(frame, elements[i], app) })
        set("latest", constructor("Observation").newInstance(frames.first(), elements.first(), null))
        set("currentTarget", app)
    }

    private fun withLastElement(packageName: String = "example.opened", installed: String = SafetyRules.OWN_PACKAGE): BackgroundDisplay {
        val display = BackgroundDisplay(
            installedPackage = installed,
            mayUse = { true },
            admitUse = { action -> action(); true },
            channelProvider = { error("response validation must not start a connection") },
        )
        setNativeScreens(display, "b7", packageName = packageName)
        return display
    }

    @Test fun onlyBackIsSentToTheBackgroundScreen() {
        val display = BackgroundDisplay(
            mayUse = { true },
            admitUse = { action -> action(); true },
            channelProvider = { error("a refused key must not reach the privileged channel") },
        )
        // An app is open on the background screen (set directly: opening one needs the channel).
        BackgroundDisplay::class.java.getDeclaredField("currentTarget").apply {
            isAccessible = true
            set(display, PhoneAppIdentity("example.opened", 10123))
        }

        for (key in PhoneAction.GlobalKey.entries - PhoneAction.GlobalKey.BACK) {
            val result = display.perform(PhoneAction.Key("b1", key))
            assertFalse(key.name, result.ok)
            assertEquals("后台屏不支持该系统键，未执行；请用返回或打开指定应用", result.message)
        }
    }
}
