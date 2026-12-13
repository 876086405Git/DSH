package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

/** The production journal is reconstructed over actual read/commit storage, not a fake count. */
class PhoneTaskJournalTest {
    private val processA = "00000000-0000-4000-8000-000000000001"
    private val processB = "00000000-0000-4000-8000-000000000002"
    private class Store {
        var value: String? = null
        var fail = false
        var writes = 0
        fun commit(next: String): Boolean { writes++; if (fail) return false; value = next; return true }
    }
    private fun journal(store: Store, process: String = processA) = PhoneTaskJournal({ store.value }, store::commit, process) { 1234 }
    private fun record(journal: PhoneTaskJournal) = journal.record((PhoneTasks().begin() as PhoneTasks.Begin.Go).owner)
    private fun PhoneTaskJournal.mark(record: PhoneTaskJournal.Record) = mark(record, PhoneToolCatalog.SCREEN, "")
    private fun tokens(store: Store) = ((Json.parse(store.value!!) as Map<*, *>)["records"] as List<*>).map { (it as Map<*, *>)["token"] }

    @Test fun earlierProcessRecordNeverRefusesAndStaysAHintUntilAcknowledged() {
        val disk = Store(); val a = journal(disk); val r = record(a)
        assertTrue(a.mark(r, PhoneToolCatalog.ANDROID_SHELL, "nohup sleep")); assertEquals(1, disk.writes)
        val raw = Json.parse(disk.value!!) as Map<*, *>
        assertEquals(setOf("version", "records"), raw.keys)
        val row = (raw["records"] as List<*>).single() as Map<*, *>
        assertEquals(setOf("token", "processInstance", "taskId", "lifecycle", "startedAt", "tool", "detail", "at"), row.keys)
        assertNull(journal(disk).refusal()) // Same App process, not a crash.
        val b = journal(disk, processB) // The App restarted mid-call (#3621).
        assertNull(b.refusal())
        assertEquals(1, b.status()["count"])
        assertEquals(mapOf("tool" to "android_shell", "detail" to "nohup sleep", "at" to 1234L), b.status()["last"])
        val current = record(b); assertTrue(b.mark(current))
        assertFalse(b.acknowledge("stale"))
        assertTrue(b.acknowledge(b.status()["batchToken"] as String))
        assertEquals(0, b.status()["count"]); assertNull(b.status()["last"])
        assertEquals(listOf(current.token), tokens(disk))
    }

    @Test fun recordWrittenBy190StillDecodesAndOnlyShowsItsTime() {
        val disk = Store().apply { value = """{"version":1,"records":[{"token":"00000000-0000-4000-8000-00000000000a",""" +
            """"processInstance":"$processA","taskId":3,"lifecycle":1,"startedAt":99}]}""" }
        val j = journal(disk, processB)
        assertNull(j.refusal())
        assertEquals("ready", j.status()["state"]); assertEquals(1, j.status()["count"])
        assertEquals(mapOf("tool" to "", "detail" to "", "at" to 99L), j.status()["last"])
        assertTrue(j.acknowledge(j.status()["batchToken"] as String))
        assertEquals(emptyList<Any>(), tokens(disk))
    }

    @Test fun failedAckKeepsTheExactBatchAndDoesNotRemoveNewProcessRecord() {
        val disk = Store(); val a = journal(disk); assertTrue(a.mark(record(a)))
        val b = journal(disk, processB); b.load(); val batch = b.status()["batchToken"] as String
        disk.fail = true; assertFalse(b.acknowledge(batch)); assertEquals("writeFailed", b.status()["error"])
        disk.fail = false; assertTrue(b.retryStorage()); assertEquals(batch, b.status()["batchToken"])
        assertTrue(b.acknowledge(batch))
        val current = record(b); assertTrue(b.mark(current))
        assertFalse(b.acknowledge(batch))
        assertEquals(listOf(current.token), tokens(disk))
    }

    @Test fun failedClearStaysVisibleAcrossAnotherSuccessfulTransactionAndRetriesOnlyItsToken() {
        val disk = Store(); val j = journal(disk); val a = record(j); val b = record(j)
        assertTrue(j.mark(a)); assertTrue(j.mark(b))
        disk.fail = true; assertFalse(j.clear(a))
        disk.fail = false; assertTrue(j.clear(b))
        assertEquals("writeFailed", j.status()["error"])
        assertTrue(j.retryStorage()); assertEquals("writeFailed", j.status()["error"])
        assertTrue(j.clear(a)); assertNull(j.status()["error"])
        assertEquals(emptyList<Any>(), tokens(disk))
    }

    @Test fun invalidRecordRequiresAnExplicitAcknowledgementAndSuccessfulWrite() {
        val bad = "{invalid"
        val disk = Store().apply { value = bad }; val j = journal(disk)
        assertEquals(PhoneTaskJournal.STORAGE_MESSAGE, j.refusal())
        assertEquals("corrupt", j.status()["state"])
        val token = j.status()["batchToken"] as String
        assertFalse(j.retryStorage())
        assertFalse(j.acknowledge("stale"))
        assertEquals(0, disk.writes)
        disk.fail = true
        assertFalse(j.acknowledge(token))
        assertEquals(bad, disk.value)
        assertEquals(token, j.status()["batchToken"])
        assertEquals("writeFailed", j.status()["error"])
        disk.fail = false
        assertTrue(j.acknowledge(token))
        assertFalse(j.acknowledge(token))
        assertNull(j.refusal())
        assertNull(journal(disk, processB).refusal())
    }

    @Test fun storageReadFailureStillRequiresARetryAndOffersNoRebuild() {
        var unavailable = true
        val j = PhoneTaskJournal({ if (unavailable) error("disk unavailable") else null }, { error("unexpected write") }, processA)
        assertFalse(j.load())
        assertEquals("loadFailed", j.status()["error"])
        assertNull(j.status()["batchToken"])
        unavailable = false
        assertTrue(j.retryStorage())
    }

    @Test fun laterActionsOfOneScopeOnlySaveInTheBackgroundAndLateClearCannotRemoveSuccessor() {
        val disk = Store(); var saved: String? = null
        val j = PhoneTaskJournal({ disk.value }, disk::commit, processA, { saved = it }) { 1234 }
        val first = record(j)
        assertTrue(j.mark(first, PhoneToolCatalog.OPEN, "com.example")); assertTrue(j.mark(first, PhoneToolCatalog.TAP, ""))
        assertEquals(1, disk.writes)
        assertEquals("tap", (((Json.parse(saved!!) as Map<*, *>)["records"] as List<*>).single() as Map<*, *>)["tool"])
        assertTrue(j.clear(first)); val next = record(j); assertTrue(j.mark(next))
        assertTrue(j.clear(first))
        assertEquals(listOf(next.token), tokens(disk))
    }

    @Test fun recordBudgetEvictsTheOldestHintsInsteadOfRefusingWork() {
        val disk = Store(); val a = journal(disk); val oldest = record(a)
        assertTrue(a.mark(oldest)); repeat(255) { assertTrue(a.mark(record(a))) }
        assertFalse(a.mark(record(a))) // Live scopes of one process still share the budget.
        val b = journal(disk, processB); b.load()
        assertEquals(256, b.status()["count"])
        val current = record(b); assertTrue(b.mark(current))
        assertEquals(256, tokens(disk).size)
        assertFalse(oldest.token in tokens(disk)); assertTrue(current.token in tokens(disk))
        assertNull(b.refusal())
    }

    @Test fun detailNeverKeepsCredentialsOrTypedText() {
        assertEquals("nohup sleep", PhoneTaskJournal.detail(mapOf("command" to "(nohup sleep 9 &); sleep 3")))
        assertEquals("curl rm", PhoneTaskJournal.detail(mapOf("command" to
            "TOKEN=abc curl -H 'Authorization: Bearer abc' https://example.com/x && rm /data/local/tmp/app.apk")))
        // A word inside quotes or glued to a quoted span is never taken for a program.
        assertEquals("echo curl", PhoneTaskJournal.detail(mapOf("command" to
            "echo \"a; secret1\" && TOKEN='x secret2 y' curl -H \"Authorization: Bearer abc\" x")))
        assertEquals("curl", PhoneTaskJournal.detail(mapOf("command" to "X='a'secret3 curl")))
        assertEquals("echo", PhoneTaskJournal.detail(mapOf("command" to "echo \"a\\\n; secret4; b\"")))
        assertEquals("https://example.com", PhoneTaskJournal.detail(mapOf("url" to "https://user:pw@example.com/cb?token=abc")))
        assertEquals("com.example", PhoneTaskJournal.detail(mapOf("steps" to listOf(
            mapOf("do" to "read"), mapOf("do" to "type", "text" to "my secret"), mapOf("do" to "open", "app" to "com.example")))))
        assertEquals("ls", PhoneTaskJournal.detail(mapOf("command" to "  ls   -la\n/sdcard ")))
        assertEquals("", PhoneTaskJournal.detail(mapOf("text" to "my secret", "id" to 3L)))
        val long = "a".repeat(119) + "\uD83D\uDE00" + "b"
        assertEquals("a".repeat(119) + "…", PhoneTaskJournal.detail(mapOf("app" to long)))
    }
}
