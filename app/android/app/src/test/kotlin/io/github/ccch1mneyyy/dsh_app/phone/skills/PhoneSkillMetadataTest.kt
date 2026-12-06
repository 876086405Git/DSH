package io.github.ccch1mneyyy.dsh_app.phone.skills

import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillMetadataTest {
    @get:Rule val folder = TemporaryFolder()
    private val runs = PhoneSkillRuns(PhoneTaskTrace())
    private val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft" }, {})
    private val document = PhoneSkillDocument("phone-search", "Search", "Search a list", "Find an item",
        listOf("example.shop"), PhoneSkillDocument.englishHeadings.mapValues { "Check the result." }, true)
    private val parameters = listOf(mapOf("name" to "query", "label" to "Search text"))
    private val script = mapOf("version" to 1L, "revision" to 1L, "parameters" to parameters,
        "steps" to listOf(mapOf("do" to "type", "text" to mapOf("parameter" to "query"))),
        "apps" to listOf(mapOf("package" to "example.shop", "version" to 7L)))

    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "native"),
            PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
    }

    private fun install(store: PhoneSkillStore, script: Map<String, Any?>? = null): PhoneSkillSaved =
        store.accept(store.putDraft(document, PhoneSkillOrigin("chat", 7), script = script).id)

    @Test fun engineCatalogAndGetRetainScriptMetadataWithoutCopyingThePlan() {
        val store = store()
        val saved = install(store, script)
        val current = store.record(saved.document.name, "miss", expectedReadFingerprint = saved.readFingerprint,
            needsRelearn = true).skill
        val catalog = service.engine(mapOf("op" to "catalog"), store, runs.epoch(), null)
        val row = (catalog["skills"] as List<*>).single() as Map<*, *>
        val detail = service.engine(mapOf("op" to "get", "name" to saved.document.name), store, runs.epoch(), null)
        for (projection in listOf(row, detail)) {
            assertEquals(true, projection["hasScript"])
            assertEquals(parameters, projection["scriptParameters"])
            assertEquals(true, projection["needsRelearn"])
            assertEquals(current.readFingerprint, projection["readFingerprint"])
            assertEquals(current.fingerprint, projection["fingerprint"])
            assertFalse(projection.containsKey("script"))
            assertFalse(projection.containsKey("sections"))
        }
        assertFalse(row.containsKey("body"))
        assertEquals(current.body, detail["body"])
        assertEquals(script, service.ui("skills.get", mapOf("name" to saved.document.name), store)["script"])
    }

    @Test fun legacySkillsStillExposeTheirBodyAndEmptyOptionalMetadata() {
        val store = store()
        val saved = install(store)
        val detail = service.engine(mapOf("op" to "get", "name" to saved.document.name), store, runs.epoch(), null)
        assertEquals(false, detail["hasScript"])
        assertEquals(emptyList<Any>(), detail["scriptParameters"])
        assertEquals(false, detail["needsRelearn"])
        assertEquals(saved.body, detail["body"])
        assertEquals(saved.readFingerprint, detail["readFingerprint"])
    }

    @Test fun manualSuspensionKeepsMetadataVisibleToTheExistingInvocationFilter() {
        val store = store()
        val saved = install(store, script)
        store.setEnabled(saved.document.name, false)
        val catalog = service.engine(mapOf("op" to "catalog"), store, runs.epoch(), null)
        val row = (catalog["skills"] as List<*>).single() as Map<*, *>
        assertEquals("suspended", row["state"])
        assertEquals("manual", row["suspensionReason"])
        assertEquals(true, row["hasScript"])
        assertEquals(parameters, row["scriptParameters"])
    }
}
