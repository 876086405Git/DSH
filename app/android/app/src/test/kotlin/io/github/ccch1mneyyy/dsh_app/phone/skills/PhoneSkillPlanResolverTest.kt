package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Either
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillPlanResolverTest {
    @get:Rule val folder = TemporaryFolder()
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)

    private fun store(directory: String = "original", appVersion: Long? = null, signature: String? = null): PhoneSkillStore {
        val root = File(folder.root, "$directory/rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "$directory/native"), PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy).also { store ->
            val doc = PhoneSkillDocument("phone-query", "Query", "Read query results", "When checking query results",
                listOf("sample.app"), PhoneSkillDocument.englishHeadings.mapValues { "Read the current app." }, true)
            val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
                "parameters" to listOf(mapOf("name" to "query", "label" to "Query")),
                "apps" to listOf(buildMap<String, Any?> {
                    put("package", "sample.app"); appVersion?.let { put("version", it) }; signature?.let { put("signature", it) }
                }),
                "steps" to listOf(mapOf("do" to "type", "text" to mapOf("parameter" to "query"),
                    "on" to mapOf("text" to "Search")))))
            store.accept(store.putDraft(doc, PhoneSkillOrigin("chat", owner.taskId), script = script.toMap()).id)
        }
    }

    internal class Worker(private val store: PhoneSkillStore) : PhoneSkillPlanResolver.Worker, AutoCloseable {
        private val executor = Executors.newSingleThreadExecutor { Thread(it, "captured-skill-worker") }
        val prepares = AtomicInteger()
        val completions = AtomicInteger()
        val threads = CopyOnWriteArrayList<String>()
        val failures = CopyOnWriteArrayList<Throwable>()
        @Volatile var current = true
        override fun prepare(work: (PhoneSkillStore) -> Either<String, PhonePlan>) = CompletableFuture<Either<String, PhonePlan>>().also { result ->
            executor.execute {
                prepares.incrementAndGet()
                try { result.complete(work(store)) }
                catch (failure: Throwable) { failures += failure; result.completeExceptionally(failure) }
            }
        }
        override fun complete(work: (Boolean) -> Unit) {
            executor.execute {
                threads += Thread.currentThread().name
                completions.incrementAndGet()
                try { work(current) } catch (failure: Throwable) { failures += failure }
            }
        }
        fun drained() { executor.submit {}.get(5, TimeUnit.SECONDS) }
        override fun close() { executor.shutdownNow() }
    }

    @Test fun productionCallbackReturnsTheOnePreparedPlanAndSettlementToTheCapturedWorker() {
        val store = store()
        Worker(store).use { worker ->
            val records = mutableListOf<PhonePlanResult>()
            val completion = PlanCallCompletion { _, _, result, _, _ -> records += result }
            var accepted: PhonePlan? = null
            val result = PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "first"), owner, runs, worker) { plan ->
                accepted = plan
                completion.bind(owner, plan)
            } as Either.Right
            assertSame(accepted, result.value)
            assertTrue(completion.begin())
            completion.closeOnce(PhonePlanResult(PlanOutcome.DONE))
            completion.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, 1))
            worker.drained()
            assertEquals(1, worker.prepares.get())
            assertEquals(1, worker.completions.get())
            assertEquals(listOf("captured-skill-worker"), worker.threads)
            assertEquals(listOf(PlanOutcome.DONE), records.map { it.outcome })
            assertEquals(1L, store.get("phone-query").status.uses)
            assertEquals(listOf("ok"), store.get("phone-query").status.recent)
            assertTrue(worker.failures.toString(), worker.failures.isEmpty())
        }
    }

    @Test fun twoPreparationsForTheSameOwnerKeepTheirOwnParametersAndCompletion() {
        val store = store()
        Worker(store).use { worker ->
            val first = PlanCallCompletion { _, _, _, _, _ -> }
            val second = PlanCallCompletion { _, _, _, _, _ -> }
            fun resolve(query: String, call: PlanCallCompletion) = (PhoneSkillPlanResolver.resolve(
                "phone-query", mapOf("query" to query), owner, runs, worker) { call.bind(owner, it) } as Either.Right).value
            val a = resolve("first", first)
            val b = resolve("second", second)
            assertEquals("first", (a.steps.single().action as PlanAction.Type).text)
            assertEquals("second", (b.steps.single().action as PlanAction.Type).text)
            assertNotSame(a.invocation, b.invocation)
            second.closeOnce(PhonePlanResult(PlanOutcome.DONE))
            first.closeOnce(PhonePlanResult(PlanOutcome.TIMEOUT, 1))
            worker.drained()
            assertEquals(2, worker.prepares.get())
            assertEquals(2, worker.completions.get())
            assertEquals(2L, store.get("phone-query").status.uses)
            assertEquals(listOf("ok", "void"), store.get("phone-query").status.recent)
            assertTrue(worker.failures.toString(), worker.failures.isEmpty())
        }
    }

    @Test fun aRetiredOriginClosesOnTheOldWorkerWithoutScoringEitherStore() {
        val original = store()
        val replacement = store("replacement")
        Worker(original).use { worker ->
            val completion = PlanCallCompletion { _, _, _, _, _ -> }
            PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "value"), owner, runs, worker) {
                completion.bind(owner, it)
            }
            val before = File(folder.root, "original").walkTopDown().filter { it.isFile }
                .associate { it.relativeTo(folder.root).path to it.readBytes().toList() }
            worker.current = false
            completion.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, 1))
            worker.drained()
            val after = File(folder.root, "original").walkTopDown().filter { it.isFile }
                .associate { it.relativeTo(folder.root).path to it.readBytes().toList() }
            assertEquals(before, after)
            assertEquals(0L, original.get("phone-query").status.uses)
            assertEquals(0L, replacement.get("phone-query").status.uses)
            assertEquals(1, worker.completions.get())
            assertEquals(listOf("captured-skill-worker"), worker.threads)
            assertTrue(worker.failures.toString(), worker.failures.isEmpty())
        }
    }

    @Test fun notificationFailureDoesNotUndoAccountingOrRetryTheInvocation() {
        val store = store()
        val key = PhoneSkillRuns.Key("original-chat", "original-run")
        assertNotNull(runs.start(owner, key.session, key.run))
        Worker(store).use { worker ->
            val completion = PlanCallCompletion { _, _, _, _, _ -> }
            val notificationFailure = IllegalStateException("Notification sink failed")
            var notices = 0
            PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "value"), owner, runs, worker,
                currentApps = { emptyList() }, onStateChange = { from, result ->
                    notices++
                    assertEquals(PhoneSkillOrigin(key.session, owner.taskId), from)
                    assertEquals("promoted", result.change)
                    assertEquals("active", store.get("phone-query").status.state)
                    assertEquals(1L, store.get("phone-query").status.uses)
                    throw notificationFailure
                }, onPrepared = { completion.bind(owner, it) })
            assertTrue(completion.begin())
            completion.closeOnce(PhonePlanResult(PlanOutcome.DONE))
            worker.drained()
            completion.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = 1))
            worker.drained()
            assertEquals(1, notices)
            assertEquals(1, worker.completions.get())
            assertEquals(1L, store.get("phone-query").status.uses)
            assertEquals(listOf("ok"), store.get("phone-query").status.recent)
            assertSame(notificationFailure, worker.failures.single())
        }
    }

    @Test fun uncommittedAndUnchangedReplayStatesDoNotPublishAnOutcome() {
        for (boundary in listOf("retired", "changed", "void")) {
            val store = store(boundary)
            val original = store.get("phone-query")
            val localRuns = PhoneSkillRuns(PhoneTaskTrace())
            assertNotNull(localRuns.start(owner, "original-chat", boundary))
            Worker(store).use { worker ->
                val completion = PlanCallCompletion { _, _, _, _, _ -> }
                val notices = mutableListOf<PhoneSkillResult>()
                PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "value"), owner, localRuns, worker,
                    currentApps = { emptyList() }, onStateChange = { _, result -> notices += result },
                    onPrepared = { completion.bind(owner, it) })
                assertTrue(completion.begin())
                when (boundary) {
                    "retired" -> worker.current = false
                    "changed" -> store.save("phone-query", display = "Updated query")
                }
                completion.closeOnce(if (boundary == "void") PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = 1)
                    else PhonePlanResult(PlanOutcome.DONE))
                worker.drained()
                assertTrue(boundary, notices.isEmpty())
                assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                val current = store.get("phone-query")
                assertEquals("trial", current.status.state)
                assertEquals(if (boundary == "void") 1L else 0L, current.status.uses)
                assertEquals(original.script, current.script)
            }
        }
    }

    @Test fun currentAppFactsAreReadForTheParsedScriptOnTheOriginalWorker() {
        val store = store(appVersion = 7, signature = "old")
        Worker(store).use { worker ->
            val packages = mutableListOf<Set<String>>()
            val threads = mutableListOf<String>()
            val completion = PlanCallCompletion { _, _, _, _, _ -> }
            val result = PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "value"), owner, runs, worker,
                currentApps = {
                    packages += it
                    threads += Thread.currentThread().name
                    listOf(PhoneSkillScript.App("sample.app", 8, "new"))
                }) { completion.bind(owner, it) }
            assertTrue(result is Either.Right)
            assertTrue(completion.begin())
            completion.closeOnce(PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 1))
            worker.drained()
            assertEquals(listOf(setOf("sample.app")), packages)
            assertEquals(listOf("captured-skill-worker"), threads)
            assertEquals(1L, store.get("phone-query").status.uses)
            assertTrue(store.get("phone-query").status.needsRelearn)
        }
    }

    @Test fun unavailableCurrentMetadataDoesNotRejectOrClaimThatTheAppChanged() {
        val store = store(appVersion = 7, signature = "old")
        Worker(store).use { worker ->
            val completion = PlanCallCompletion { _, _, _, _, _ -> }
            val result = PhoneSkillPlanResolver.resolve("phone-query", mapOf("query" to "value"), owner, runs, worker,
                currentApps = { listOf(PhoneSkillScript.App("sample.app")) }) { completion.bind(owner, it) }
            assertTrue(result is Either.Right)
            assertTrue(completion.begin())
            completion.closeOnce(PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 1))
            worker.drained()
            assertEquals(listOf("miss"), store.get("phone-query").status.recent)
            assertFalse(store.get("phone-query").status.needsRelearn)
        }
    }

    @Test fun preparationFailuresDoNotQueryApplicationMetadata() {
        val store = store()
        Worker(store).use { worker ->
            for ((name, params) in listOf("phone-missing" to mapOf("query" to "value"), "phone-query" to emptyMap())) {
                val result = PhoneSkillPlanResolver.resolve(name, params, owner, runs, worker,
                    currentApps = { error("No executable script was prepared") }, onPrepared = null)
                assertTrue(result is Either.Left)
            }
            assertEquals(0L, store.get("phone-query").status.uses)
        }
    }
}
