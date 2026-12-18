package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundTaskSlot
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

/** Actual registry, preparation, Core, owner ledger and workers; only device services are fake. */
class PhoneBackgroundCapacityTest {
    private class Fixture(val park: ((Long) -> Boolean)? = null) : AutoCloseable {
        val time = AtomicLong(1_000)
        private val ids = AtomicLong()
        val worker = SerialWorker("capacity-main", time::get) { false }
        private val backgroundWorkers = java.util.Collections.synchronizedList(mutableListOf<SerialWorker>())
        val pool = Executors.newCachedThreadPool()
        val a = PhoneAppIdentity("sample.a", 10123)
        val b = PhoneAppIdentity("sample.b", 10124)
        val c = PhoneAppIdentity("sample.c", 10125)
        val d = PhoneAppIdentity("sample.d", 10126)
        @Volatile var limit = 1
        @Volatile var prepare: (PhoneTaskSessions.Task, PhoneTasks.Owner) -> String? = { _, _ -> null }
        @Volatile var onDriver: (PhoneScreen) -> Unit = {}
        @Volatile var read: (PhoneScreen) -> Unit = {}
        @Volatile var apps: List<AppEntry> = listOf(AppEntry("A", a), AppEntry("B", b), AppEntry("C", c), AppEntry("D", d))
        @Volatile var open: (PhoneAppIdentity) -> ActionResult = { ActionResult(true, "opened", backgroundOpenConfirmed = true) }
        @Volatile var changed: () -> Unit = {}
        @Volatile var cleanup: (Long) -> Unit = {}
        private fun core(tasks: PhoneTasks): PhoneCore {
            val ledger = PhoneTaskObservations(tasks)
            val drivers = PhoneScreen.entries.associateWith { screen -> object : PhoneDriver {
                override val screen = screen
                override fun availability() = Availability(true)
                override fun foregroundPackage(): String? = null
                override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot { read(screen); return ScreenSnapshot("${screen.prefix}1", "synthetic", null, null) }
                override fun open(target: PhoneAppIdentity) = this@Fixture.open(target)
                override fun target(screenId: String, elementId: Int): TargetInfo? = null
                override fun perform(action: PhoneAction) = error("unused")
                override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            } }
            return PhoneCore(object : PhoneEnv {
                override fun enabled() = true
                override fun policies() = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
                override fun isLocked() = false
                override fun driver(screen: PhoneScreen) = drivers.getValue(screen)
                override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver { onDriver(screen); return ledger.bind(drivers.getValue(screen), owner) }
                override fun gate(): UserGate? = null
                override fun a11yState() = A11yState.CONNECTED
                override fun backgroundUnavailable() = "unavailable"
                override fun notifyFix(kind: String) {}
                override fun zone() = ZoneId.of("UTC")
                override fun sleep(ms: Long) {}
                override fun system() = object : SystemApi {
                    override fun apps() = this@Fixture.apps
                    override fun isInstalled(pkg: String) = true
                    override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(TestSystemLaunch(SystemTarget.Known(app)))
                    override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unused")
                    override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unused")
                    override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult = error("unused")
                    override fun notify(title: String, text: String): SysResult = error("unused")
                    override fun clipboardSet(text: String): SysResult = error("unused")
                    override fun clipboardGet(): SysResult = error("unused")
                }
            }, tasks, ActionLog(), worker)
        }
        private val legacy = PhoneTasks(clock = time::get, idSource = ids::incrementAndGet)
        val sessions = PhoneTaskSessions(time::get, ids::incrementAndGet,
            { tasks, _ -> core(tasks) }, legacy, core(legacy), { changed() }, settleResources = { cleanup(it) },
            createBackgroundWorker = { SerialWorker("capacity-background", time::get) { false }.also { backgroundWorkers += it } },
            backgroundCapacity = { limit }, parkScreen = park, prepareBackground = { task, owner -> prepare(task, owner) })
        fun task(session: String) = sessions.all().single { it.sessionId == session }
        fun open(session: String, target: PhoneAppIdentity = a): ToolOutput = sessions.run(
            sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1)), PhoneToolCatalog.OPEN,
            mapOf("app" to target.packageName, "background" to true))
        fun screen(session: String, background: Boolean = false) = sessions.run(
            sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1)), PhoneToolCatalog.SCREEN, mapOf("background" to background))
        fun waitFor(session: String, screen: String): CountDownLatch {
            val latch = CountDownLatch(1)
            changed = { if (sessions.snapshot().any { it["sessionId"] == session && it["waitingForScreen"] == screen }) latch.countDown() }
            return latch
        }
        fun capacity(value: Int) { limit = value; sessions.backgroundCapacityChanged() }
        fun view(session: String) = sessions.snapshot().single { it["sessionId"] == session }
        fun holdWaiting(session: String, screen: String, release: CountDownLatch): CountDownLatch {
            val entered = CountDownLatch(1)
            val claimed = java.util.concurrent.atomic.AtomicBoolean()
            changed = {
                if (sessions.snapshot().any { it["sessionId"] == session && it["waitingForScreen"] == screen } && claimed.compareAndSet(false, true)) {
                    entered.countDown()
                    var interrupted = false
                    try {
                        while (true) try { check(release.await(5, TimeUnit.SECONDS)); break }
                        catch (_: InterruptedException) { interrupted = true }
                    } finally { if (interrupted) Thread.currentThread().interrupt() }
                }
            }
            return entered
        }
        fun end(session: String) { sessions.admitEnd(session, "run")?.let(sessions::settleEnd) }
        override fun close() { pool.shutdownNow(); worker.shutdown(); backgroundWorkers.toList().forEach { it.shutdown() } }
    }

    @Test fun onlyAnAttributedBackgroundHolderCanEnterTheParkingCallback() {
        val attempts = mutableListOf<Long>()
        Fixture(park = { attempts += it; true }).use { f ->
            val released = mutableListOf<Long>()
            f.cleanup = { released += it }
            assertFalse(f.screen("main-only").isError)
            val mainId = f.task("main-only").tasks.snapshot().id
            f.end("main-only")
            val call = f.sessions.admit(null)
            val legacy = checkNotNull(call.task)
            assertFalse(f.sessions.run(call, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            val legacyId = legacy.tasks.snapshot().id
            f.sessions.finish(legacy)
            assertTrue(attempts.isEmpty())
            assertEquals(listOf(mainId, legacyId), released)
            assertTrue(f.sessions.parkedDisplays().isEmpty())
        }
    }

    @Test fun independentlyOwnedScreensSurviveBothEndOrdersAndRenewWithTheirSession() {
        for (first in listOf("a", "b")) Fixture(park = { true }).use { f ->
            f.capacity(2)
            val releases = mutableListOf<Long>()
            f.cleanup = { releases += it }
            fun call(run: String, tool: String, args: Map<String, Any?>) = f.sessions.run(
                f.sessions.admit(PhoneCaller("chat", run, "call", 1)), tool, args)
            for ((run, app) in listOf("a" to f.a, "b" to f.b)) {
                assertFalse(call(run, PhoneToolCatalog.OPEN, mapOf("app" to app.packageName, "background" to true)).isError)
            }
            val ids = f.sessions.all().filter { it.sessionId == "chat" }.map { it.tasks.snapshot().id }.toSet()
            assertEquals(2, ids.size)
            val second = if (first == "a") "b" else "a"
            fun end(run: String) = f.sessions.settleEnd(checkNotNull(f.sessions.admitEnd("chat", run)))
            end(first)
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
            // The surviving run counts as fresh activity for the other run's parked display.
            assertFalse(call(second, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            f.time.incrementAndGet()
            f.sessions.expireParkedDisplays()
            assertTrue(releases.isEmpty())
            end(second)
            assertEquals(ids, f.sessions.parkedDisplays().map { it["taskId"] }.toSet())
            assertEquals(2, f.sessions.backgroundHeldSlots())
            // Both a later phone turn and a text-only turn renew all surviving screens.
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 2)
            assertFalse(call("next", PhoneToolCatalog.APPS, emptyMap()).isError)
            f.time.addAndGet(2)
            f.sessions.expireParkedDisplays()
            assertTrue(releases.isEmpty())
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 3)
            assertTrue(f.sessions.localTurnStarted(0, "chat"))
            f.time.incrementAndGet()
            f.sessions.expireParkedDisplays()
            assertTrue(releases.isEmpty())
            assertTrue(f.sessions.sessionRemoved(0, "chat"))
            assertTrue(releases.containsAll(ids))
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun parkedScreenHasNoRunAuthorityAndStaysInCapacityUntilItsOriginalCleanupReceipt() {
        Fixture(park = { true }).use { f ->
            f.capacity(2)
            val releases = mutableListOf<Long>()
            f.cleanup = { releases += it }
            assertFalse(f.open("A").isError)
            val task = f.task("A")
            val owner = checkNotNull(task.tasks.activeOwner())
            f.end("A")
            assertFalse(task.tasks.isCurrent(owner))
            assertNull(task.backgroundWorker)
            assertEquals(emptyList<Long>(), releases)
            assertEquals(1, f.sessions.backgroundHeldSlots())
            assertEquals("A", f.sessions.parkedDisplay(owner.taskId)?.get("sessionId"))
            val next = PhoneCaller("A", "next", "call", runLifecycle = 1)
            var preparations = 0
            f.prepare = { _, _ -> preparations++; null }
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
            val foreground = f.sessions.run(f.sessions.admit(next), PhoneToolCatalog.SCREEN, emptyMap())
            assertFalse(foreground.isError)
            assertEquals(0, preparations)
            assertEquals(1, f.sessions.backgroundHeldSlots())
            f.time.incrementAndGet()
            f.sessions.expireParkedDisplays()
            assertTrue(releases.isEmpty())
            assertFalse(f.sessions.sessionRemoved(100, "A"))
            assertTrue(f.sessions.sessionRemoved(0, "another"))
            assertTrue(releases.isEmpty())
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
            f.cleanup = { releases += it; error("unconfirmed") }
            f.sessions.expireParkedDisplays()
            assertEquals(listOf(owner.taskId), releases)
            assertEquals(true, f.sessions.parkedDisplay(owner.taskId)?.get("cleanupFailed"))
            assertEquals(1, f.sessions.backgroundHeldSlots())
            f.sessions.expireParkedDisplays()
            assertEquals(1, releases.size)
            f.cleanup = { releases += it }
            assertTrue(f.sessions.retryCleanup(owner.taskId))
            assertEquals(listOf(owner.taskId, owner.taskId), releases)
            assertNull(f.sessions.parkedDisplay(owner.taskId))
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun nextBackgroundCallReleasesOnlyItsOwnParkedScreenBeforePreparingAFreshOwner() {
        Fixture(park = { true }).use { f ->
            f.capacity(2)
            assertFalse(f.open("A").isError)
            val old = checkNotNull(f.task("A").tasks.activeOwner())
            f.end("A")
            assertFalse(f.open("B", f.b).isError)
            val other = checkNotNull(f.task("B").tasks.activeOwner())
            f.end("B")
            val order = mutableListOf<String>()
            f.cleanup = { order += "release $it" }
            f.prepare = { _, owner ->
                assertNotEquals(old.taskId, owner.taskId)
                assertNull(f.sessions.parkedDisplay(old.taskId))
                order += "prepare"; null
            }
            f.read = { order += "read" }
            val next = f.sessions.admit(PhoneCaller("A", "next", "call", 1))
            assertFalse(f.sessions.run(next, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            assertEquals(listOf("release ${old.taskId}", "prepare", "read"), order)
            assertNotNull(f.sessions.parkedDisplay(other.taskId))
            assertEquals(2, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun unconfirmedReleaseBlocksDispatchUntilANewRequestCanCleanUp() {
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("A").isError)
            val old = checkNotNull(f.task("A").tasks.activeOwner())
            f.end("A")
            val attempts = mutableListOf<Long>()
            var prepares = 0
            f.cleanup = { attempts += it; check(attempts.size > 1) }
            f.prepare = { _, _ -> prepares++; null }
            fun screen(call: String) = f.sessions.run(f.sessions.admit(PhoneCaller("A", "next", call, 1)),
                PhoneToolCatalog.SCREEN, mapOf("background" to true))
            assertTrue(screen("first").isError)
            assertEquals(0, prepares)
            assertEquals(true, f.sessions.parkedDisplay(old.taskId)?.get("cleanupFailed"))
            assertFalse(screen("second").isError)
            assertEquals(listOf(old.taskId, old.taskId), attempts)
            assertEquals(1, prepares)
            assertNull(f.sessions.parkedDisplay(old.taskId))
        }
    }

    @Test fun occupiedScreenCanDrainOnIdleWithoutAnotherCallOrATightRetryLoop() {
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("A").isError)
            val id = f.task("A").tasks.snapshot().id
            f.end("A")
            val attempts = mutableListOf<Long>()
            f.cleanup = { attempts += it; check(attempts.size == 3) }
            val next = f.sessions.admit(PhoneCaller("A", "next", "call", 1))
            assertTrue(f.sessions.run(next, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            for (count in 1..2) {
                f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
                f.sessions.expireParkedDisplays()
                assertEquals(count, attempts.size)
                assertEquals(1, f.sessions.backgroundHeldSlots())
                f.time.incrementAndGet()
                f.sessions.expireParkedDisplays()
            }
            assertEquals(listOf(id, id, id), attempts)
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun deadlineDuringParkedCleanupPreventsNewChannelPreparation() {
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("A").isError)
            f.end("A")
            f.cleanup = { f.time.incrementAndGet() }
            f.prepare = { _, _ -> error("expired request must not prepare a channel") }
            val next = f.sessions.admit(PhoneCaller("A", "next", "call", 1), f.time.get() + 1)
            assertTrue(f.sessions.run(next, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun aDeadOriginalPeerFreesTheParkedSessionAndDriverSlotsTogether() {
        val slot = BackgroundTaskSlot<String, Any>(Any())
        val peer = Any()
        var gone = false
        var sends = 0
        Fixture(park = { id -> slot.seal(id).isNotEmpty() }).use { f ->
            f.cleanup = { id ->
                check(slot.releaseSealed(slot.seal(id)) { gone || run { sends++; false } })
            }
            assertFalse(f.open("A").isError)
            val owner = checkNotNull(f.task("A").tasks.activeOwner())
            assertNotNull(slot.acquire(owner, peer, 1, { true }) { "original" })
            f.end("A")
            assertTrue(f.sessions.sessionRemoved(0, "A"))
            assertEquals(true, f.sessions.parkedDisplay(owner.taskId)?.get("cleanupFailed"))
            assertEquals(1, f.sessions.backgroundHeldSlots())
            assertSame(peer, slot.boundPeer)
            assertTrue(slot.deadPeerOwners { gone }.isEmpty())

            gone = true
            val owners = slot.deadPeerOwners { it === peer && gone }
            assertEquals(listOf(owner), owners)
            f.sessions.backgroundPeerDied(owners.single())
            assertEquals(1, sends)
            assertNull(slot.boundPeer)
            assertNull(f.sessions.parkedDisplay(owner.taskId))
            assertEquals(0, f.sessions.backgroundHeldSlots())
            assertFalse(f.open("B").isError)
        }
    }

    @Test fun aPeerLostWhileParkingRetiresItsOriginalWithoutPublishingADeadSlot() {
        for (gone in listOf(false, true)) {
            val original = Any()
            val slot = BackgroundTaskSlot<Any, Any>(Any())
            val sealed = CountDownLatch(1)
            val publish = CountDownLatch(1)
            Fixture(park = { id ->
                val record = slot.seal(id).single()
                sealed.countDown()
                check(publish.await(5, TimeUnit.SECONDS))
                record.peer === original
            }).use { f ->
                var releases = 0
                f.cleanup = { id ->
                    check(slot.releaseSealed(slot.seal(id)) { releases++; true })
                }
                assertFalse(f.open("chat").isError)
                val owner = checkNotNull(f.task("chat").tasks.activeOwner())
                assertNotNull(slot.acquire(owner, original, 1, { true }) { Any() })
                val end = f.pool.submit { f.end("chat") }
                try {
                    assertTrue(sealed.await(5, TimeUnit.SECONDS))
                    assertNull(f.sessions.parkedDisplay(owner.taskId))
                    slot.deadPeerOwners { gone && it === original }.forEach(f.sessions::backgroundPeerDied)
                    assertEquals(0, releases)
                    publish.countDown()
                    end.get(5, TimeUnit.SECONDS)
                    assertEquals(!gone, f.sessions.parkedDisplay(owner.taskId) != null)
                    assertEquals(if (gone) 0 else 1, f.sessions.backgroundHeldSlots())
                    assertEquals(if (gone) 1 else 0, releases)
                    assertEquals(!gone, slot.boundPeer === original)
                } finally { publish.countDown() }
            }
        }
    }

    @Test fun aDeadPeerEndsOnlyItsMatchingActiveLifetimeAsAnEnvironmentStop() {
        Fixture().use { f ->
            f.capacity(2)
            assertFalse(f.open("A").isError)
            val a = f.task("A")
            val lost = checkNotNull(a.tasks.activeOwner())
            assertFalse(f.open("B", f.b).isError)
            val b = f.task("B")
            val other = checkNotNull(b.tasks.activeOwner())
            f.sessions.backgroundPeerDied(lost)
            assertNull(a.tasks.activeOwner())
            assertEquals(PhoneTasks.StopSource.ENVIRONMENT, a.tasks.snapshot().stopSource)
            assertTrue(b.tasks.isCurrent(other))
            assertEquals(1, f.sessions.backgroundHeldSlots())
            f.sessions.backgroundPeerDied(lost)
            assertTrue(b.tasks.isCurrent(other))
            assertEquals(1, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun aFailedStopOrScreenOffCleanupNeverReopensTheRetiredRunOrItsDriver() {
        for (screenOff in listOf(false, true)) Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val original = f.task("chat")
            val old = checkNotNull(original.tasks.activeOwner())
            f.end("chat")
            f.cleanup = { error("still present") }
            if (screenOff) f.sessions.stopAll("screen off", PhoneTasks.StopSource.SCREEN_OFF)
            else assertTrue(f.sessions.stopParked(old.taskId))
            assertFalse(original.tasks.isCurrent(old))
            assertEquals(true, f.sessions.parkedDisplay(old.taskId)?.get("cleanupFailed"))
            assertEquals(1, f.sessions.backgroundHeldSlots())
            var prepares = 0
            f.prepare = { _, _ -> prepares++; null }
            val later = f.sessions.admit(PhoneCaller("chat", "later", "call", 1))
            val result = f.sessions.run(later, PhoneToolCatalog.SCREEN, mapOf("background" to true))
            assertTrue(result.isError)
            assertEquals(0, prepares)
        }
    }

    @Test fun textOnlyTurnExtendsIdleOnceAndAFiredCloseCannotBeRevivedOrSentTwice() {
        Fixture(park = { true }).use { f ->
            val releases = mutableListOf<Long>()
            f.cleanup = { releases += it }
            assertFalse(f.open("chat").isError)
            val id = f.task("chat").tasks.snapshot().id
            f.end("chat")
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
            assertFalse(f.sessions.localTurnStarted(4, "chat"))
            assertTrue(f.sessions.localTurnStarted(0, "chat"))
            f.time.incrementAndGet()
            f.sessions.expireParkedDisplays()
            assertTrue(releases.isEmpty())
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS - 1)
            assertFalse(f.sessions.localTurnStarted(0, "chat"))
            val due = mutableListOf<() -> Unit>()
            f.sessions.expireParkedDisplays { due += it }
            f.sessions.expireParkedDisplays { due += it }
            f.sessions.sessionRemoved(0, "chat")
            assertEquals(1, due.size)
            assertTrue(releases.isEmpty())
            assertEquals(true, f.sessions.parkedDisplay(id)?.get("releasing"))
            due.single().invoke()
            assertEquals(listOf(id), releases)
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun closeDuringAnUnconfirmedIdleReleaseUsesTheSamePhysicalSlotForOneRetry() {
        for (retrySucceeds in listOf(false, true)) Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val id = f.task("chat").tasks.snapshot().id
            f.end("chat")
            f.time.addAndGet(PhoneTaskSessions.PARK_IDLE_MS)
            val releases = mutableListOf<Long>()
            f.cleanup = { physicalId ->
                releases += physicalId
                assertEquals(1, f.sessions.backgroundHeldSlots())
                assertEquals(true, f.sessions.parkedDisplay(id)?.get("releasing"))
                // Another close during the follow-up must not start a third attempt.
                f.sessions.sessionRemoved(0, "chat")
                if (releases.size == 1 || !retrySucceeds) error("unconfirmed")
            }
            f.sessions.expireParkedDisplays()
            assertEquals(listOf(id, id), releases)
            if (retrySucceeds) assertNull(f.sessions.parkedDisplay(id))
            else assertEquals(true, f.sessions.parkedDisplay(id)?.get("cleanupFailed"))
            f.sessions.expireParkedDisplays()
            assertEquals(2, releases.size)
            assertEquals(if (retrySucceeds) 0 else 1, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun parkedLocalAndCompanionScreensOnlyRespondToTheirOwnHostCloseOrGlobalStop() {
        Fixture(park = { true }).use { f ->
            f.capacity(3)
            val releases = mutableListOf<Long>()
            f.cleanup = { releases += it }
            val domain = PhoneTaskSessions.CompanionDomain()
            fun run(session: String, source: PhoneTaskSessions.CompanionDomain?): Long {
                val caller = PhoneCaller(session, "run", "call", runLifecycle = 1)
                val admission = f.sessions.admitFrom(caller, companionDomain = source)
                assertFalse(f.sessions.run(admission, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
                val id = checkNotNull(admission.task).tasks.snapshot().id
                val ended = checkNotNull(f.sessions.admitEndFrom(session, "run", companionDomain = source))
                f.sessions.settleEnd(ended)
                return id
            }
            val chat = run("chat", null)
            val companion = run("companion:room", domain)
            assertEquals(2, f.sessions.backgroundHeldSlots())
            f.sessions.sessionRemoved(0, "companion:room")
            f.sessions.closeCompanionDisplays(PhoneTaskSessions.CompanionDomain())
            assertTrue(releases.isEmpty())
            f.sessions.sessionRemoved(0, "chat")
            assertEquals(listOf(chat), releases)
            assertNull(f.sessions.admit(PhoneCaller("chat", "late", "call", 1)).task)
            f.sessions.closeCompanionDisplays(domain)
            assertNull(f.sessions.admitFrom(PhoneCaller("companion:room", "late", "call", 1), companionDomain = domain).task)
            assertEquals(listOf(chat, companion), releases)
            val final = run("other", null)
            f.sessions.stopAll("screen off", PhoneTasks.StopSource.SCREEN_OFF)
            assertEquals(listOf(chat, companion, final), releases)
            assertEquals(0, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun threeAppOpensKeepThreeOriginalLanesAndFourthWaitsWithoutTakingMain() {
        Fixture().use { f ->
            f.capacity(3)
            assertFalse(f.open("A", f.a).isError); assertFalse(f.open("B", f.b).isError); assertFalse(f.open("C", f.c).isError)
            assertEquals(3, f.sessions.backgroundHeldSlots())
            assertEquals(3, listOf("A", "B", "C").map { f.task(it).backgroundWorker }.distinct().size)
            assertTrue(listOf("A", "B", "C").all { f.view(it)["backgroundSlot"] == true })
            val waiting = f.waitFor("D", "background")
            val d = f.pool.submit<ToolOutput> { f.open("D", f.d) }
            assertTrue(waiting.await(5, TimeUnit.SECONDS)); assertFalse(d.isDone)
            // D did not take MAIN while waiting for BG. An existing holder can open again.
            assertFalse(f.open("A", f.a).isError)
            f.end("B")
            assertFalse(d.get(5, TimeUnit.SECONDS).isError); assertEquals(3, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun downshiftKeepsOriginalHoldersAndDoesNotRevokeAnAcquiredButUnbuiltDriver() {
        Fixture().use { f ->
            f.capacity(3); assertFalse(f.screen("A", true).isError); assertFalse(f.screen("B", true).isError)
            val entered = CountDownLatch(1); val proceed = CountDownLatch(1)
            f.onDriver = { if (it == PhoneScreen.BACKGROUND) { entered.countDown(); check(proceed.await(5, TimeUnit.SECONDS)) } }
            val c = f.pool.submit<ToolOutput> { f.screen("C", true) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS)); assertEquals(3, f.sessions.backgroundHeldSlots())
                f.capacity(1); proceed.countDown(); assertFalse(c.get(5, TimeUnit.SECONDS).isError)
                f.onDriver = {}; assertFalse(f.screen("A", true).isError)
                val waiting = f.waitFor("D", "background")
                val d = f.pool.submit<ToolOutput> { f.screen("D", true) }
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                f.end("A"); f.end("B"); assertFalse(d.isDone); assertEquals(1, f.sessions.backgroundHeldSlots())
                f.end("C"); assertFalse(d.get(5, TimeUnit.SECONDS).isError)
                } finally { proceed.countDown() }
        }
    }

    @Test fun increasingLimitWakesTheActualWaiter() {
        Fixture().use { f ->
                assertFalse(f.screen("A", true).isError)
                val waiting = f.waitFor("B", "background")
                val b = f.pool.submit<ToolOutput> { f.screen("B", true) }
                assertTrue(waiting.await(5, TimeUnit.SECONDS)); f.capacity(2)
                assertFalse(b.get(5, TimeUnit.SECONDS).isError); assertEquals(2, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun unavailableRejectsNewSlotsWakesWaitersAndDoesNotRevokeAnExistingSlot() {
        Fixture().use { f ->
                assertFalse(f.screen("A", true).isError)
                val waiting = f.waitFor("B", "background")
                val b = f.pool.submit<ToolOutput> { f.screen("B", true) }
                assertTrue(waiting.await(5, TimeUnit.SECONDS)); f.capacity(0)
                val failure = b.get(5, TimeUnit.SECONDS)
                assertTrue(failure.isError); assertFalse(failure.text.contains("等待环"))
                assertFalse(f.screen("A", true).isError); assertEquals(1, f.sessions.backgroundHeldSlots())
                assertTrue(f.screen("C", true).isError); assertFalse(f.view("C")["backgroundSlot"] as Boolean)
        }
    }

    @Test fun preparationIsBeforeLeasesOutsideWorkersAndSkipsMainCalls() {
        Fixture().use { f ->
                val entered = CountDownLatch(1); val proceed = CountDownLatch(1); val preparations = AtomicLong()
                f.prepare = { task, owner ->
                preparations.incrementAndGet(); assertTrue(task.tasks.isCurrent(owner))
                assertEquals(0, f.sessions.backgroundHeldSlots()); assertNull(task.activeWorker)
                entered.countDown(); check(proceed.await(5, TimeUnit.SECONDS)); null
                }
                val bg = f.pool.submit<ToolOutput> { f.screen("B", true) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                assertFalse(f.screen("A").isError); assertEquals(1L, preparations.get())
                f.sessions.stop(f.task("B"), "stop preparing")
                proceed.countDown(); assertTrue(bg.get(5, TimeUnit.SECONDS).isError)
                assertEquals(0, f.sessions.backgroundHeldSlots())
                } finally { proceed.countDown() }
        }
    }

    @Test fun backgroundPreparationConsumesTheOriginalAdmissionDeadlineBeforeAnyLease() {
        Fixture().use { f ->
            val reads = AtomicLong()
            f.read = { reads.incrementAndGet() }
            f.prepare = { _, _ -> f.time.addAndGet(PhoneCore.MAX_TOTAL_MS); null }
            val result = f.screen("expired", true)
            assertTrue(result.isError)
            assertTrue(result.text.contains("总期限"))
            assertEquals(0L, reads.get())
            assertEquals(0, f.sessions.backgroundHeldSlots())
            assertTrue(f.task("expired").resourcesReleased)
            assertNull(f.task("expired").backgroundWorker)
        }
    }

    @Test fun freeingABackgroundSlotCannotAdmitAnExpiredOriginalCall() {
        Fixture().use { f ->
            assertFalse(f.screen("holder", true).isError)
            val admission = f.sessions.admit(PhoneCaller("waiter", "run", "call", runLifecycle = 1))
            f.time.addAndGet(PhoneCore.MAX_TOTAL_MS - 1_000)
            val reads = AtomicLong(); f.read = { reads.incrementAndGet() }
            val waiting = f.waitFor("waiter", "background")
            val result = f.pool.submit<ToolOutput> {
                f.sessions.run(admission, PhoneToolCatalog.SCREEN, mapOf("background" to true))
            }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                f.time.addAndGet(1_000)
                f.end("holder")
                val output = result.get(5, TimeUnit.SECONDS)
                assertTrue(output.isError); assertTrue(output.text.contains("总期限"))
                assertEquals(0L, reads.get())
                assertEquals(0, f.sessions.backgroundHeldSlots())
                assertTrue(f.task("waiter").resourcesReleased)
                assertNull(f.task("waiter").backgroundWorker)
            } finally { f.end("holder"); f.end("waiter") }
        }
    }

    @Test fun capacityChangesDoNotResetTheSingleResourceWaitBudget() {
        Fixture().use { f ->
                f.capacity(3)
                for (s in listOf("A", "B", "C")) assertFalse(f.screen(s, true).isError)
                val waiting = f.waitFor("D", "background")
                val d = f.pool.submit<ToolOutput> { f.screen("D", true) }
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                f.time.addAndGet(15_000); f.capacity(2)
                f.time.addAndGet(15_001); f.capacity(3)
                val result = d.get(5, TimeUnit.SECONDS)
                assertTrue(result.isError); assertTrue(result.text.contains("30 秒"))
                assertEquals(3, f.sessions.backgroundHeldSlots())
        }
    }

    @Test fun anExternalBackgroundHolderCanFreeEitherSlotWithoutAFakeAndCycle() {
        Fixture().use { f ->
                f.capacity(2); assertFalse(f.screen("B", true).isError); assertFalse(f.screen("C", true).isError)
                assertFalse(f.screen("A").isError)
                val bWaiting = f.waitFor("B", "main")
                val b = f.pool.submit<ToolOutput> { f.screen("B") }
                assertTrue(bWaiting.await(5, TimeUnit.SECONDS))
                val aWaiting = f.waitFor("A", "background")
                val a = f.pool.submit<ToolOutput> { f.screen("A", true) }
                assertTrue(aWaiting.await(5, TimeUnit.SECONDS)); assertFalse(a.isDone)
                f.end("C"); assertFalse(a.get(5, TimeUnit.SECONDS).isError)
                f.end("A"); assertFalse(b.get(5, TimeUnit.SECONDS).isError)
        }
    }

    @Test fun oneSlotDetectsTheRealClosedMainBackgroundWait() {
        Fixture().use { f ->
                assertFalse(f.screen("B", true).isError); assertFalse(f.screen("A").isError)
                val releaseWaiter = CountDownLatch(1)
                val waiting = f.holdWaiting("B", "main", releaseWaiter)
                val b = f.pool.submit<ToolOutput> { f.screen("B") }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                val a = f.screen("A", true)
                assertTrue(a.isError); assertTrue(a.text.contains("等待环"))
                releaseWaiter.countDown(); f.end("A"); assertFalse(b.get(5, TimeUnit.SECONDS).isError)
            } finally { releaseWaiter.countDown() }
        }
    }

    @Test fun downshiftNeedsEnoughExternalReleasesNotMerelyOneExternalHolder() {
        Fixture().use { f ->
            f.capacity(3); for (s in listOf("B", "C", "D")) assertFalse(f.screen(s, true).isError)
            assertFalse(f.screen("A").isError)
            val releaseWaiter = CountDownLatch(1)
            val waiting = f.holdWaiting("B", "main", releaseWaiter)
            val b = f.pool.submit<ToolOutput> { f.screen("B") }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS)); f.capacity(1)
                val a = f.screen("A", true)
                assertTrue(a.isError); assertTrue(a.text.contains("等待环"))
                // Even releasing C and D leaves B occupying the only allowed slot.
                f.end("C"); f.end("D"); assertEquals(1, f.sessions.backgroundHeldSlots())
                releaseWaiter.countDown(); f.end("A"); assertFalse(b.get(5, TimeUnit.SECONDS).isError)
            } finally { releaseWaiter.countDown() }
        }
    }

    @Test fun stoppedWaitingOwnerIsNotAClosedWaitMemberAndCleanupFailureStillHoldsCapacity() {
        Fixture().use { f ->
            assertFalse(f.screen("B", true).isError); assertFalse(f.screen("A").isError)
            val releaseWaiter = CountDownLatch(1)
            val waiting = f.holdWaiting("B", "main", releaseWaiter)
            val b = f.pool.submit<ToolOutput> { f.screen("B") }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                f.cleanup = { error("release unconfirmed") }
                assertTrue(f.sessions.stop(f.task("B"), "stop"))
                // B is still inside its real wait callback and has not cleared waitingOwner.
                assertNotNull(f.task("B").waitingOwner)
                assertEquals(1, f.sessions.backgroundHeldSlots()); assertNull(f.sessions.tryReserveSelfCheck())
                val aWaiting = f.waitFor("A", "background")
                val a = f.pool.submit<ToolOutput> { f.screen("A", true) }
                assertTrue(aWaiting.await(5, TimeUnit.SECONDS)); assertFalse(a.isDone)
                releaseWaiter.countDown(); assertTrue(b.get(5, TimeUnit.SECONDS).isError)
                assertTrue(f.task("B").cleanupFailed)
                f.cleanup = {}; assertTrue(f.sessions.retryCleanup(f.task("B").tasks.snapshot().id))
                assertFalse(a.get(5, TimeUnit.SECONDS).isError)
            } finally { releaseWaiter.countDown() }
        }
    }

    @Test fun pausedResourceWaiterRetainsItsOwnerAndParticipatesInARealCycle() {
        Fixture().use { f ->
            assertFalse(f.screen("B", true).isError); assertFalse(f.screen("A").isError)
            val releaseWaiter = CountDownLatch(1)
            val waiting = f.holdWaiting("B", "main", releaseWaiter)
            val b = f.pool.submit<ToolOutput> { f.screen("B") }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                val owner = f.task("B").tasks.activeOwner()!!
                assertTrue(f.task("B").tasks.setPausedIfCurrent(owner, true))
                val a = f.screen("A", true)
                assertTrue(a.isError); assertTrue(a.text.contains("等待环"))
                assertTrue(f.task("B").tasks.isCurrent(owner))
                f.task("B").tasks.setPausedIfCurrent(owner, false)
                releaseWaiter.countDown(); f.end("A"); assertFalse(b.get(5, TimeUnit.SECONDS).isError)
            } finally { releaseWaiter.countDown() }
        }
    }

    @Test fun anAbandonedBodyKeepsItsSlotAcrossRetirementUntilItsRealExit() {
        Fixture().use { f ->
            val entered = CountDownLatch(1); val exit = CountDownLatch(1); val cleaned = CountDownLatch(1)
            f.read = { if (it == PhoneScreen.BACKGROUND) { entered.countDown(); awaitUninterruptibly(exit) } }
            f.cleanup = { cleaned.countDown() }
            val a = f.pool.submit<ToolOutput> { f.screen("A", true) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                // Retirement only interrupts a running body. First exercise the real budget
                // abandonment path while this fixture deliberately retains that body.
                f.time.addAndGet(PhoneCore.budgetMs(PhoneToolCatalog.SCREEN) + 1)
                assertTrue(a.get(5, TimeUnit.SECONDS).isError)
                assertTrue(f.task("A").running)
                f.sessions.retire(); assertEquals(1, f.sessions.backgroundHeldSlots())
                assertNull(f.sessions.tryReserveSelfCheck())
                exit.countDown(); assertTrue(cleaned.await(5, TimeUnit.SECONDS))
                // Registry removal follows the cleanup callback; a status callback observes that commit.
                val released = CountDownLatch(1)
                f.changed = { if (f.sessions.backgroundHeldSlots() == 0) released.countDown() }
                if (f.sessions.backgroundHeldSlots() == 0) released.countDown()
                assertTrue(released.await(5, TimeUnit.SECONDS))
                } finally { exit.countDown() }
        }
    }

    @Test fun freeBackgroundSlotsDoNotBypassPackageUidOrUnknownAppHolders() {
        for (second in listOf(PhoneAppIdentity("alias.app", 10123), PhoneAppIdentity("sample.a", 20123))) Fixture().use { f ->
            f.capacity(3); assertFalse(f.open("A", f.a).isError)
            f.apps = listOf(AppEntry("Alias", second), AppEntry("C", f.c))
            val waiting = CountDownLatch(1)
            f.changed = { if (f.sessions.snapshot().any { it["sessionId"] == "B" && it["waitingForApp"] != null }) waiting.countDown() }
            val b = f.pool.submit<ToolOutput> { f.open("B", second) }
            assertTrue(waiting.await(5, TimeUnit.SECONDS)); assertEquals(1, f.sessions.backgroundHeldSlots())
            assertEquals(mapOf("kind" to "known", "packageName" to second.packageName), f.view("B")["waitingForApp"])
            assertFalse(f.open("C", f.c).isError); assertEquals(2, f.sessions.backgroundHeldSlots())
            val unknownWaiting = CountDownLatch(1)
            f.changed = { if (f.sessions.snapshot().any { it["sessionId"] == "D" && it["waitingForApp"] != null }) unknownWaiting.countDown() }
            val d = f.pool.submit<ToolOutput> { f.screen("D") }
            assertTrue(unknownWaiting.await(5, TimeUnit.SECONDS))
            f.end("A"); assertFalse(b.get(5, TimeUnit.SECONDS).isError); assertFalse(d.isDone)
            f.end("B"); assertFalse(d.isDone)
            f.end("C"); assertFalse(d.get(5, TimeUnit.SECONDS).isError)
        }
    }

    @Test fun aSeparateAppWaitClosureDoesNotRejectAWaiterThatCanUseAnExternalSlot() {
        Fixture().use { f ->
            f.capacity(3)
            assertFalse(f.open("A", f.a).isError); assertFalse(f.open("B", f.b).isError)
            assertFalse(f.screen("C", true).isError)
            val aWaiting = CountDownLatch(1); val bWaiting = CountDownLatch(1); val releaseWaiters = CountDownLatch(1)
            val captured = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
            f.changed = {
                for ((name, latch) in listOf("A" to aWaiting, "B" to bWaiting)) {
                    if (f.sessions.snapshot().any { it["sessionId"] == name && it["waitingForApp"] != null } && captured.add(name)) {
                        latch.countDown(); awaitUninterruptibly(releaseWaiters)
                    }
                }
            }
            val a = f.pool.submit<ToolOutput> { f.open("A", f.b) }
            try {
                assertTrue(aWaiting.await(5, TimeUnit.SECONDS))
                val b = f.pool.submit<ToolOutput> { f.open("B", f.a) }
                assertTrue(bWaiting.await(5, TimeUnit.SECONDS))
                val dWaiting = f.waitFor("D", "background")
                val d = f.pool.submit<ToolOutput> { f.screen("D", true) }
                assertTrue(dWaiting.await(5, TimeUnit.SECONDS)); assertFalse(d.isDone)
                f.end("C"); assertFalse(d.get(5, TimeUnit.SECONDS).isError)
                // End the two genuine callers without allowing either to act on the other's app.
                f.sessions.stop(f.task("A"), "test done"); f.sessions.stop(f.task("B"), "test done")
                releaseWaiters.countDown()
                assertTrue(a.get(5, TimeUnit.SECONDS).isError); assertTrue(b.get(5, TimeUnit.SECONDS).isError)
            } finally { releaseWaiters.countDown() }
        }
    }

    @Test fun threeBackgroundBodiesCanRunWhileTheSameTaskAndFourthTaskStayQueued() {
        Fixture().use { f ->
            f.capacity(3)
            val entered = CountDownLatch(3); val exit = CountDownLatch(1); val reads = AtomicLong()
            f.read = { if (it == PhoneScreen.BACKGROUND) { reads.incrementAndGet(); entered.countDown(); awaitUninterruptibly(exit) } }
            val running = listOf("A", "B", "C").map { name -> f.pool.submit<ToolOutput> { f.screen(name, true) } }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS)); assertEquals(3L, reads.get())
                val secondA = f.pool.submit<ToolOutput> { f.screen("A", true) }
                val dWaiting = f.waitFor("D", "background")
                val d = f.pool.submit<ToolOutput> { f.screen("D", true) }
                assertTrue(dWaiting.await(5, TimeUnit.SECONDS)); assertNull(f.task("D").activeWorker)
                assertFalse(secondA.isDone); assertEquals(3L, reads.get())
                exit.countDown(); running.forEach { assertFalse(it.get(5, TimeUnit.SECONDS).isError) }
                assertFalse(secondA.get(5, TimeUnit.SECONDS).isError); assertFalse(d.isDone)
                f.end("C"); assertFalse(d.get(5, TimeUnit.SECONDS).isError)
            } finally { exit.countDown() }
        }
    }

    @Test fun stopAfterActionBeforeReplyRecoversOnRunEndOrNextTurn() {
        // Case 1: user stops after phone action completes and before assistant reply; initial
        // cleanup fails once, then RunEnd retries cleanup once and frees the slot.
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val stopped = f.task("chat")
            val id = stopped.tasks.snapshot().id
            val attempts = mutableListOf<Long>()
            f.cleanup = { attempts += it; check(attempts.size > 1) }
            assertTrue(f.sessions.stop(stopped, "user stopped before reply"))
            assertTrue(stopped.cleanupFailed)
            assertFalse(stopped.resourcesReleased)
            assertEquals(1, f.sessions.backgroundHeldSlots())

            f.sessions.admitEnd("chat", "run", "other")?.let(f.sessions::settleEnd)
            assertEquals(listOf(id, id), attempts)
            assertFalse(stopped.cleanupFailed)
            assertTrue(stopped.resourcesReleased)
            assertTrue(stopped.endSettled)
            assertTrue(f.sessions.parkedDisplays().isEmpty())
            assertEquals(0, f.sessions.backgroundHeldSlots())

            val next = f.sessions.admit(PhoneCaller("chat", "next", "call", 1))
            assertFalse(f.sessions.run(next, PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
        }

        // Case 2: cleanup fails on both stop and RunEnd, leaving the old holder failed in
        // backgroundHolders; the next turn retries it cleanly instead of waiting 30s.
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val stopped = f.task("chat")
            val id = stopped.tasks.snapshot().id
            val attempts = mutableListOf<Long>()
            var prepares = 0
            f.prepare = { _, _ -> prepares++; null }
            f.cleanup = { attempts += it; check(attempts.size >= 4) }
            assertTrue(f.sessions.stop(stopped, "user stopped before reply"))
            f.sessions.admitEnd("chat", "run", "other")?.let(f.sessions::settleEnd)
            assertTrue(stopped.cleanupFailed)
            assertEquals(2, attempts.size)
            assertEquals(1, f.sessions.backgroundHeldSlots())

            val stillBlocked = f.sessions.run(
                f.sessions.admit(PhoneCaller("chat", "next-fail", "call", 1)),
                PhoneToolCatalog.SCREEN, mapOf("background" to true),
            )
            assertTrue(stillBlocked.isError)
            assertTrue(stillBlocked.text.contains("旧后台屏尚未确认释放"))
            assertEquals(0, prepares)
            assertEquals(3, attempts.size)

            val recovered = f.sessions.run(
                f.sessions.admit(PhoneCaller("chat", "next-ok", "call", 1)),
                PhoneToolCatalog.SCREEN, mapOf("background" to true),
            )
            assertFalse(recovered.isError)
            assertEquals(listOf(id, id, id, id), attempts)
            assertEquals(1, prepares)
            assertFalse(stopped.cleanupFailed)
            assertTrue(stopped.resourcesReleased)
        }

        // Case 3: stop cleanup is still in-flight (closing == true) when RunEnd arrives, fails,
        // and the owed retry queued by settleEnd finishes cleanup once.
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val stopped = f.task("chat")
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val attempts = AtomicLong()
            f.cleanup = {
                if (attempts.incrementAndGet() == 1L) {
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    error("transient release failure")
                }
            }
            val stopping = f.pool.submit<Boolean> { f.sessions.stop(stopped, "user stopped before reply") }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                assertTrue(stopped.closing)
                f.sessions.admitEnd("chat", "run", "other")?.let(f.sessions::settleEnd)
                release.countDown()
                assertTrue(stopping.get(5, TimeUnit.SECONDS))
                assertEquals(2L, attempts.get())
                assertTrue(stopped.resourcesReleased)
                assertFalse(stopped.cleanupFailed)
                assertEquals(0, f.sessions.backgroundHeldSlots())
            } finally { release.countDown() }
        }
    }

    @Test fun nextBackgroundCallWaitsForInFlightParkedReleaseInsteadOfFailingImmediately() {
        Fixture(park = { true }).use { f ->
            assertFalse(f.open("chat").isError)
            val oldId = f.task("chat").tasks.snapshot().id
            f.end("chat")
            val entered = CountDownLatch(1)
            val finish = CountDownLatch(1)
            f.cleanup = { id ->
                assertEquals(oldId, id)
                entered.countDown()
                check(finish.await(5, TimeUnit.SECONDS))
            }
            val stopping = f.pool.submit { assertTrue(f.sessions.stopParked(oldId)) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                assertEquals(true, f.sessions.parkedDisplay(oldId)?.get("releasing"))
                val next = f.pool.submit<ToolOutput> {
                    f.sessions.run(
                        f.sessions.admit(PhoneCaller("chat", "next", "call", 1)),
                        PhoneToolCatalog.SCREEN, mapOf("background" to true),
                    )
                }
                Thread.sleep(60)
                assertFalse(next.isDone)
                finish.countDown()
                stopping.get(5, TimeUnit.SECONDS)
                assertFalse(next.get(5, TimeUnit.SECONDS).isError)
                assertNull(f.sessions.parkedDisplay(oldId))
            } finally { finish.countDown() }
        }
    }

    private fun awaitUninterruptibly(latch: CountDownLatch) {
        var interrupted = false
        try {
                while (true) try { check(latch.await(5, TimeUnit.SECONDS)); return }
                catch (_: InterruptedException) { interrupted = true }
        } finally { if (interrupted) Thread.currentThread().interrupt() }
    }
}
