package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

// Fixtures were written by the real Store at 677acffb6dc33c9453a2812dc618599e4d8e4f00,
// before intervention outcomes and the scoring window changed. Do not regenerate with the current Store.
class PhoneSkillLegacyScoreWindowTest {
    @get:Rule val tmp = TemporaryFolder()
    private val name = "phone-legacy-score"
    private val root get() = File(tmp.root, "rootfs")
    private val privateDir get() = File(tmp.root, "private")
    private val record get() = File(privateDir, "records/$name.json")
    private val pending get() = File(privateDir, "records/$name.pending")
    private val files get() = listOf("private/records/$name.json", "private/drafts.json",
        "rootfs/root/.dsh/skills/$name/SKILL.md", "rootfs/root/.dsh/skills/$name/script.json",
        "rootfs/root/.dsh/skills/$name/.state.json")
    private val deletedFiles get() = listOf("private/records/$name.json", "private/drafts.json",
        "rootfs/root/.dsh/skills/.archive/$name/1700000002000.md",
        "rootfs/root/.dsh/skills/.archive/$name/1700000002000.script.json")
    private var now = 1_700_000_001_000L

    private fun store() = PhoneSkillStore(root, privateDir, { it }, { it }) { now++ }
    private fun guest(file: String) = File(root, "root/.dsh/skills/$name/$file")
    private fun resource(snapshot: String, path: String) =
        javaClass.getResourceAsStream("/phone/skills/legacy-score/$snapshot/$path")!!.use { it.readBytes() }
    private fun install(snapshot: String) {
        for (path in if (snapshot == "deleted") deletedFiles else files) File(tmp.root, path).also {
            it.parentFile.mkdirs()
            it.writeBytes(resource(snapshot, path))
        }
    }
    private fun row(snapshot: String) = Json.parseStrict(
        resource(snapshot, "private/records/$name.json").toString(Charsets.UTF_8)) as Map<*, *>
    private fun status(row: Map<*, *>) = row["status"] as Map<*, *>
    private fun bytes() = files.associateWith { File(tmp.root, it).readBytes() }
    private fun unchanged(before: Map<String, ByteArray>) {
        for ((path, value) in before) assertArrayEquals(path, value, File(tmp.root, path).readBytes())
    }

    private fun preserved(row: Map<*, *>, saved: PhoneSkillSaved) {
        val old = status(row)
        assertEquals(old["state"], saved.status.state)
        assertEquals(old["uses"], saved.status.uses)
        assertEquals(old["recent"], saved.status.recent)
        assertEquals(old["proven"], saved.status.proven)
        assertEquals(old["lastAccepted"], saved.status.lastAccepted)
        assertEquals(old["suspensionReason"], saved.status.suspensionReason)
        assertEquals(old["needsRelearn"], saved.status.needsRelearn)
        assertEquals(row["body"], saved.body)
        assertEquals(row["script"], saved.script)
        assertEquals(row["updated"], saved.updatedAt)
        assertEquals((row["versions"] as List<*>).map { (it as Map<*, *>)["at"] }, saved.history)
        assertEquals(skillFingerprint(row["body"] as String), saved.fingerprint)
    }

    private fun recordAndReopen(outcome: String): PhoneSkillResult {
        val result = store().record(name, outcome)
        assertEquals(result.skill, store().get(name))
        return result
    }

    @Test fun aLegacyActiveWindowStartsFreshAndKeepsNewScoresAcrossReopens() {
        install("active")
        val old = row("active")
        val legacy = status(old)
        assertEquals("active", legacy["state"])
        assertEquals(3L, legacy["uses"])
        assertEquals(listOf("miss", "ok", "ok"), legacy["recent"])
        assertEquals(legacy["recent"], legacy["scored"])
        assertEquals(true, legacy["proven"])
        assertEquals(true, legacy["needsRelearn"])
        assertNotNull(legacy["lastAccepted"])
        assertNotNull(old["script"])
        val originalBytes = bytes()
        val original = store().get(name)
        preserved(old, original)
        unchanged(originalBytes)

        val first = recordAndReopen("miss")
        val unscored = recordAndReopen("void")
        val second = recordAndReopen("miss")
        println("LEGACY_SCORE second_state=${second.skill.status.state} uses=${second.skill.status.uses} " +
            "scored=${second.skill.status.scored}")
        // The valid old record and all real writes/reopens precede this new-policy oracle.
        assertEquals("active", second.skill.status.state)
        assertNull(first.change)
        assertNull(unscored.change)
        assertNull(second.change)
        assertEquals(listOf("miss"), first.skill.status.scored)
        assertEquals(first.skill.status.scored, unscored.skill.status.scored)
        assertEquals(5L, unscored.skill.status.uses)
        assertEquals(listOf("miss", "miss"), second.skill.status.scored)

        val third = recordAndReopen("miss")
        assertEquals("suspended", third.change)
        assertEquals("suspended", third.skill.status.state)
        assertEquals("misses", third.skill.status.suspensionReason)
        assertEquals(7L, third.skill.status.uses)
        assertEquals(listOf("ok", "miss", "void", "miss", "miss"), third.skill.status.recent)
        assertEquals(listOf("miss", "miss", "miss"), third.skill.status.scored)
        assertEquals(original.document, third.skill.document)
        assertEquals(original.source, third.skill.source)
        assertEquals(original.from, third.skill.from)
        assertEquals(original.script, third.skill.script)
        assertEquals(original.history, third.skill.history)
        assertEquals(original.readFingerprint, third.skill.readFingerprint)
        assertEquals(original.status.lastAccepted, third.skill.status.lastAccepted)
        assertEquals(original.status.needsRelearn, third.skill.status.needsRelearn)
        assertArrayEquals(originalBytes.getValue("rootfs/root/.dsh/skills/$name/script.json"),
            guest("script.json").readBytes())
        val oldMirror = Json.parseStrict(resource("active",
            "rootfs/root/.dsh/skills/$name/.state.json").toString(Charsets.UTF_8)) as Map<*, *>
        val mirror = Json.parseStrict(guest(".state.json").readText()) as Map<*, *>
        assertEquals(oldMirror.keys, mirror.keys)
        assertEquals(legacy.keys, third.skill.status.toMap().keys)
    }

    @Test fun aLegacySuspensionRemainsUntilTheUserExplicitlyEnablesIt() {
        install("suspended")
        val old = row("suspended")
        val legacy = status(old)
        assertEquals("suspended", legacy["state"])
        assertEquals("misses", legacy["suspensionReason"])
        assertEquals(3L, legacy["uses"])
        assertEquals(listOf("ok", "miss", "miss"), legacy["recent"])
        assertEquals(legacy["recent"], legacy["scored"])
        assertEquals(true, legacy["proven"])
        val originalBytes = bytes()
        val original = store().get(name)
        preserved(old, original)
        val ignored = recordAndReopen("miss")
        assertNull(ignored.change)
        assertEquals(original, ignored.skill)
        unchanged(originalBytes)

        val enabled = store().setEnabled(name, true)
        assertEquals(enabled, store().get(name))
        assertEquals("active", enabled.status.state)
        assertNull(enabled.status.suspensionReason)
        assertTrue(enabled.status.scored.isEmpty())
        assertEquals(original.status.uses, enabled.status.uses)
        assertEquals(original.status.recent, enabled.status.recent)
        assertEquals(original.status.lastAccepted, enabled.status.lastAccepted)
        assertEquals(original.status.needsRelearn, enabled.status.needsRelearn)
        assertEquals(original.readFingerprint, enabled.readFingerprint)
        val next = recordAndReopen("miss")
        assertEquals("active", next.skill.status.state)
        assertEquals(listOf("miss"), next.skill.status.scored)
        assertEquals(4L, next.skill.status.uses)
    }

    @Test fun aLegacyPendingStatusRecoversOnceWithoutScoringAnotherUse() {
        install("active-before-final-ok")
        val before = row("active-before-final-ok")
        val after = row("active")
        assertEquals(2L, status(before)["uses"])
        assertEquals(listOf("miss", "ok"), status(before)["recent"])
        assertEquals(status(before)["recent"], status(before)["scored"])
        assertEquals(3L, status(after)["uses"])
        assertEquals(listOf("miss", "ok", "ok"), status(after)["recent"])
        assertEquals(status(after)["recent"], status(after)["scored"])
        assertEquals("active", status(before)["state"])
        assertEquals("active", status(after)["state"])
        assertEquals(before["body"], after["body"])
        assertEquals(before["script"], after["script"])
        assertEquals(before["versions"], after["versions"])
        assertEquals(status(before)["lastAccepted"], status(after)["lastAccepted"])
        assertEquals(name, PhoneSkillDocument.parseMarkdown(before["body"] as String).name)
        assertEquals(name, PhoneSkillDocument.parseMarkdown(after["body"] as String).name)
        val fingerprint = skillFingerprint(before["body"] as String)
        assertEquals(fingerprint, skillFingerprint(guest("SKILL.md").readText()))
        val mirrorBefore = guest(".state.json").readBytes()
        // Reconstruct commit's durable prefix from the same old writer's before/after records.
        // finish clears only these transient fields; accounting and content stay verbatim.
        pending.writeText(Json.write(after + mapOf("previous" to fingerprint,
            "previousScript" to null, "statusOnly" to true)))
        assertArrayEquals(resource("active-before-final-ok", "private/records/$name.json"), record.readBytes())

        val recovered = store().get(name)
        preserved(after, recovered)
        assertFalse(pending.exists())
        assertArrayEquals(mirrorBefore, guest(".state.json").readBytes())
        assertArrayEquals(resource("active", "rootfs/root/.dsh/skills/$name/SKILL.md"), guest("SKILL.md").readBytes())
        assertArrayEquals(resource("active", "rootfs/root/.dsh/skills/$name/script.json"), guest("script.json").readBytes())
        println("LEGACY_PENDING state=${recovered.status.state} uses=${recovered.status.uses} " +
            "scored=${recovered.status.scored}")
        assertTrue(recovered.status.scored.isEmpty())
        val confirmed = Json.parseStrict(record.readText()) as Map<*, *>
        assertEquals(3L, status(confirmed)["uses"])
        // Recovery keeps the old private representation for exact derived-mirror identity.
        assertArrayEquals(resource("active", "private/records/$name.json"), record.readBytes())
        val confirmedBytes = record.readBytes()
        assertEquals(recovered, store().get(name))
        assertArrayEquals(confirmedBytes, record.readBytes())
        val next = recordAndReopen("miss")
        assertEquals(4L, next.skill.status.uses)
        assertEquals(listOf("miss"), next.skill.status.scored)
        assertEquals("active", next.skill.status.state)
    }

    @Test fun anUnmarkedLegacyRecordStillRequiresAListOfStringScores() {
        val old = row("active")
        val legacy = status(old)
        for (malformed in listOf(legacy.filterKeys { it != "scored" },
            legacy + ("scored" to listOf(7L)))) {
            install("active")
            record.writeText(Json.write(old + ("status" to malformed)))
            val invalidBytes = record.readBytes()
            assertThrows(RuntimeException::class.java) { store().get(name) }
            assertArrayEquals(invalidBytes, record.readBytes())
            assertFalse(pending.exists())
        }
    }

    @Test fun legacyDeletedNamesRemainReusableAfterConfirmedOrPendingRecovery() {
        val before = row("active")
        val deleted = row("deleted") // The same old writer's completed delete, including its archive.
        assertNull(deleted["body"])
        assertEquals(status(before), status(deleted))
        for (staged in listOf(false, true)) {
            root.deleteRecursively()
            privateDir.deleteRecursively()
            if (staged) {
                install("active")
                pending.writeText(Json.write(deleted + mapOf("previous" to skillFingerprint(before["body"] as String),
                    "previousScript" to skillFingerprint(Json.write(before["script"])), "statusOnly" to false)))
            } else {
                install("deleted")
                // The committed delete immediately before its final derived-mirror removal.
                guest(".state.json").also {
                    it.parentFile.mkdirs()
                    it.writeBytes(resource("active", "rootfs/root/.dsh/skills/$name/.state.json"))
                }
            }
            val listing = store().list()
            assertTrue(listing.skills.isEmpty())
            assertEquals(listOf(name), listing.archived)
            assertFalse(pending.exists())
            val confirmed = record.readBytes()
            assertEquals(listing, store().list())
            assertArrayEquals(confirmed, record.readBytes())
            val document = PhoneSkillDocument.parseMarkdown(before["body"] as String)
            val draft = store().putDraft(document, PhoneSkillOrigin("legacy-deletion", 7))
            val accepted = store().accept(draft.id)
            assertEquals(0L, accepted.status.uses)
            assertTrue(accepted.status.scored.isEmpty())
            assertEquals(accepted, store().get(name))
        }
    }

    @Test fun restoreClearsALegacyWindowButPreservesACurrentWindow() {
        install("deleted")
        val old = status(row("deleted"))
        assertEquals(listOf("miss", "ok", "ok"), old["scored"])
        val confirmed = record.readBytes()
        assertEquals(listOf(name), store().list().archived)
        assertArrayEquals(confirmed, record.readBytes())
        val restored = store().restore(name)
        assertEquals(restored, store().get(name))
        assertEquals(old["state"], restored.status.state)
        assertEquals(old["uses"], restored.status.uses)
        assertEquals(old["recent"], restored.status.recent)
        assertEquals(old["proven"], restored.status.proven)
        assertEquals(old["lastAccepted"], restored.status.lastAccepted)
        assertEquals(old["suspensionReason"], restored.status.suspensionReason)
        assertFalse(restored.status.needsRelearn)
        assertTrue(restored.status.scored.isEmpty())

        val current = recordAndReopen("miss").skill
        assertEquals(listOf("miss"), current.status.scored)
        store().delete(name)
        val restoredCurrent = store().restore(name)
        assertEquals(current.status, restoredCurrent.status)
        assertEquals(restoredCurrent, store().get(name))
        val second = recordAndReopen("miss")
        assertEquals("active", second.skill.status.state)
        assertEquals(listOf("miss", "miss"), second.skill.status.scored)
        assertEquals("suspended", recordAndReopen("miss").skill.status.state)
    }

    @Test fun deletingAfterLegacyMetadataRecoveryKeepsTheOriginalMirrorIdentity() {
        install("active")
        val before = row("active")
        val renamed = row("renamed") // Actual old Store.save changed only display, not status.
        assertEquals(status(before), status(renamed))
        assertNotEquals(before["body"], renamed["body"])
        val mirror = guest(".state.json").readBytes()
        pending.writeText(Json.write(renamed + mapOf("previous" to skillFingerprint(before["body"] as String),
            "previousScript" to skillFingerprint(Json.write(before["script"])), "statusOnly" to false)))
        val recovered = store().get(name)
        preserved(renamed, recovered)
        assertTrue(recovered.status.scored.isEmpty())
        assertFalse(pending.exists())
        assertArrayEquals(mirror, guest(".state.json").readBytes())
        val confirmed = record.readBytes()
        assertEquals(recovered, store().get(name))
        assertArrayEquals(confirmed, record.readBytes())

        store().delete(name)
        assertFalse(guest("").exists())
        // Keep only the original sidecar at delete's finish-before-projectState prefix.
        guest(".state.json").also { it.parentFile.mkdirs(); it.writeBytes(mirror) }
        val draft = store().putDraft(recovered.document, PhoneSkillOrigin("legacy-renamed", 7))
        val accepted = store().accept(draft.id)
        assertEquals(0L, accepted.status.uses)
        assertTrue(accepted.status.scored.isEmpty())
        assertEquals(accepted, store().get(name))
    }
}
