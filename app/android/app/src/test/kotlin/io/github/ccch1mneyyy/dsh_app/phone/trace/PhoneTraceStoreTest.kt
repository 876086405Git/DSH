package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Test

class PhoneTraceStoreTest {
    @Test fun storesTheMostRecentFiftyTasksAcrossReloads() {
        var disk: String? = null
        val store = PhoneTraceStore({ disk }, { disk = it; true })
        val trace = PhoneTrace({ 100L }, { assertTrue(store.append(it)) }, "00000000-0000-0000-0000-000000000001")
        repeat(55) { trace.call(null, null, "screen", 100) { ToolOutput("private") } }
        val reloaded = PhoneTraceStore({ disk }, { true }).all()
        assertEquals(50, reloaded.size)
        assertTrue((reloaded.first()["trace_id"] as String).endsWith("-6"))
        assertTrue((reloaded.last()["trace_id"] as String).endsWith("-55"))
        assertFalse(disk!!.contains("private"))
    }

    @Test fun aFailedWriteKeepsItsPlaceAfterPersistenceRecovers() {
        var disk: String? = null
        var reads = 0
        var writes = 0
        val store = PhoneTraceStore({ reads++; disk }, { value ->
            writes++
            if (writes > 1) disk = value
            writes > 1
        })
        val time = AtomicLong(100)
        val trace = PhoneTrace(time::get, { store.append(it) })
        fun read() = trace.call(null, null, "screen", time.getAndIncrement()) { ToolOutput("Calendar") }

        read()
        val first = store.recordsWithCurrent(trace).single()
        assertEquals(false, first["persisted"])
        assertEquals(true, first["storage_error"])
        read()
        read()
        val listed = store.recordsWithCurrent(trace)
        assertEquals(listOf(102L, 101L, 100L), listed.map { it["start_ms"] })
        assertEquals(listOf(true, true, false), listed.map { it["persisted"] })
        assertTrue(listed.none { it["storage_error"] == true })
        assertEquals(1, reads)
        assertEquals(3, writes)
        assertEquals(listOf(101L, 102L), PhoneTraceStore({ disk }, { false }).all().map { it["start_ms"] })
    }

    @Test fun currentRowsDisplaceOlderProcessRowsAcrossAClockResetAndKeepTheirLiveValues() {
        var disk: String? = null
        val store = PhoneTraceStore({ disk }, { disk = it; true })
        val older = PhoneTrace({ 90_000L }, { store.append(it) })
        repeat(PhoneTraceStore.MAX_TASKS) {
            older.call(null, null, "screen", 90_000L) { ToolOutput("Calendar") }
        }
        val oldIds = store.all().map { it["trace_id"] }
        val time = AtomicLong(10)
        lateinit var fresh: Map<String, Any?>
        val current = PhoneTrace(time::get, { fresh = it })
        current.call(null, null, "screen", 10L) { ToolOutput("Notes") }
        // A stored row with the same identity cannot override the current value.
        store.append(fresh + ("start_ms" to 9L))
        val tasks = PhoneTasks(clock = time::get).also { task -> task.addListener { current.state(task, it) } }
        time.set(20)
        current.call(tasks, null, "screen", 20L) {
            current.bind((tasks.begin() as PhoneTasks.Begin.Go).owner)
            ToolOutput("Notes")
        }

        val listed = store.recordsWithCurrent(current)
        assertEquals(PhoneTraceStore.MAX_TASKS, listed.size)
        assertEquals(listOf(20L, 10L), listed.take(2).map { it["start_ms"] })
        assertEquals(listOf(false, true), listed.take(2).map { it["completed"] })
        assertEquals(listOf(false, true), listed.take(2).map { it["persisted"] })
        assertEquals(oldIds.drop(2).asReversed(), listed.drop(2).map { it["trace_id"] })
        assertEquals(listed.size, listed.distinctBy { it["trace_id"] }.size)
    }

    @Test fun delayedCompletionCannotEvictANewerTaskFromTheDiskRing() {
        val now = AtomicLong(100)
        var disk: String? = null
        val store = PhoneTraceStore({ disk }, { disk = it; true })
        val firstReady = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        val trace = PhoneTrace(now::get, { record ->
            if ((record["trace_id"] as String).endsWith("-1")) {
                firstReady.countDown()
                check(releaseFirst.await(5, TimeUnit.SECONDS))
            }
            check(store.append(record))
        }, "00000000-0000-0000-0000-000000000001")
        val first = Thread {
            try { trace.call(null, null, "screen", now.get()) { ToolOutput("first") } }
            catch (error: Throwable) { failure.set(error) }
        }.apply { isDaemon = true; start() }
        try {
            assertTrue(firstReady.await(5, TimeUnit.SECONDS))
            repeat(50) {
                val at = now.incrementAndGet()
                trace.call(null, null, "screen", at) { ToolOutput("next") }
            }
        } finally {
            releaseFirst.countDown()
            first.join(5_000)
        }
        assertFalse(first.isAlive)
        assertNull(failure.get())
        val live = trace.current().map { it["trace_id"] }
        val reloaded = PhoneTraceStore({ disk }, { true }).all().map { it["trace_id"] }
        assertEquals(50, reloaded.size)
        assertEquals(live, reloaded)
        assertTrue((reloaded.first() as String).endsWith("-2"))
        assertTrue((reloaded.last() as String).endsWith("-51"))
    }

    @Test fun failedCommitPreservesThePreviousDiskRingAndTheLiveRecord() {
        var disk: String? = null
        var canWrite = true
        val store = PhoneTraceStore({ disk }, { if (canWrite) { disk = it; true } else false })
        val trace = PhoneTrace({ 100L }, { store.append(it) })
        trace.call(null, null, "screen", 100) { ToolOutput("one") }
        val before = disk
        canWrite = false
        val result = trace.call(null, null, "screen", 100) { ToolOutput("two") }
        assertEquals("two", result.text)
        assertEquals(before, disk)
        assertTrue(store.failed)
        assertEquals(2, trace.current().size)
        assertEquals(1, PhoneTraceStore({ disk }, { true }).all().size)
    }

    @Test fun unknownPersistedFieldsNeverReturnFromARead() {
        var row: Map<String, Any?>? = null
        PhoneTrace({ 100L }, { row = it }).call(null, null, "screen", 100) { ToolOutput("body") }
        val dirty = checkNotNull(row) + mapOf("screen_text" to "secret")
        val disk = Json.write(mapOf("schema_version" to 1, "tasks" to listOf(dirty)))
        val value = PhoneTraceStore({ disk }, { true }).all()
        assertFalse(Json.write(value).contains("secret"))
        assertFalse(Json.write(value).contains("screen_text"))
    }

    @Test fun unknownInterruptedStepTimingsSurviveReloads() {
        var row: Map<String, Any?>? = null
        PhoneTrace({ 110L }, { row = it }).call(null, null, "run", 100) { ToolOutput("stopped", true) }
        val task = checkNotNull(row)
        @Suppress("UNCHECKED_CAST")
        val call = (task["calls"] as List<Map<String, Any?>>).single()
        val step = mapOf("index" to 0L, "resolve_ms" to 2L, "act_ms" to null,
            "wait_ms" to null, "waited_for" to "none")
        val partial = task + ("calls" to listOf(call + ("steps" to listOf(step))))
        var disk: String? = null
        val store = PhoneTraceStore({ disk }, { disk = it; true })
        assertTrue(store.append(partial))
        val reloaded = PhoneTraceStore({ disk }, { true }).all().single()
        @Suppress("UNCHECKED_CAST")
        val restoredCall = (reloaded["calls"] as List<Map<String, Any?>>).single()
        @Suppress("UNCHECKED_CAST")
        val restoredStep = (restoredCall["steps"] as List<Map<String, Any?>>).single()
        assertEquals(2L, restoredStep["resolve_ms"])
        for (key in listOf("act_ms", "wait_ms")) {
            assertTrue(restoredStep.containsKey(key))
            assertNull(restoredStep[key])
        }
    }

    @Test fun corruptStorageIsReportedWithoutReplacingIt() {
        var writes = 0
        val store = PhoneTraceStore({ "broken" }, { writes++; true })
        var row: Map<String, Any?>? = null
        PhoneTrace({ 100L }, { row = it }).call(null, null, "screen", 100) { ToolOutput("body") }
        assertFalse(store.append(checkNotNull(row)))
        assertTrue(store.failed)
        assertEquals(0, writes)
    }
}
