package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.file.DirectoryIteratorException
import java.nio.file.DirectoryNotEmptyException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import java.security.MessageDigest
import java.util.UUID

internal class AcceptedSkillWriteException(val fingerprint: String, cause: IOException) : IOException(cause)

/** Access on RuntimeController's serialized rootfs worker. No task or registry lock crosses IO.
 * Only the app-private record is authoritative. An app-private staged publication is replayed
 * after interruption; a conflicting independently edited guest document is never silently replaced. */
internal class PhoneSkillStore(
    rootfs: File, privateDir: File,
    private val clean: (PhoneSkillDocument) -> PhoneSkillDocument,
    private val cleanLegacy: (String) -> String,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val root = rootfs.canonicalFile.toPath()
    private val privateRoot = privateDir.toPath().toAbsolutePath().normalize()
    private val records get() = directory(directory(privateRoot).resolve("records"))
    private val pendingFile get() = directory(privateRoot).resolve("drafts.json")
    private val knowledgeFile get() = privateRoot.resolve("knowledge.json")
    private val skills: Path get() {
        val home = root.resolve("root/.dsh")
        if (!Files.isDirectory(home, NOFOLLOW_LINKS) || home.toFile().canonicalFile.toPath() != home)
            throw IOException("Skill home is unavailable.")
        return directory(home.resolve("skills"))
    }

    private data class Version(val at: Long, val body: String, val script: Map<String, Any?>? = null) {
        fun disk() = mapOf("at" to at, "body" to body, "script" to script)
    }

    private data class Record(val name: String, val body: String?, val status: PhoneSkillStatus, val updated: Long,
        val versions: List<Version>, val script: Map<String, Any?>? = null, val previous: String? = null,
        val previousScript: String? = null, val statusOnly: Boolean = false, val legacyScoring: Boolean = false) {
        // Old misses have no stored source; keep mirror bytes until accounting or enablement writes a new status.
        fun currentStatus() = if (legacyScoring) status.copy(scored = emptyList()) else status
        fun disk() = mapOf("body" to body,
            "status" to status.toMap().let { if (legacyScoring) it else it + ("scoringVersion" to 1L) }, "updated" to updated,
            "versions" to versions.map { it.disk() }, "script" to script, "previous" to previous,
            "previousScript" to previousScript, "statusOnly" to statusOnly)
    }

    fun knowledge(packageName: String): Map<String, Any?> = readKnowledge().let {
        mapOf("version" to 2, "package" to packageName,
            "groups" to it.apps[packageName].orEmpty().map(PhoneSkillPageKnowledge.Group::toMap),
            "closedControls" to it.closedControls[packageName].orEmpty())
    }

    fun rememberKnowledge(observed: Map<String, List<PhoneSkillPageKnowledge.Group>>,
        closedControls: Map<String, List<String>> = emptyMap()) {
        if (observed.values.all { it.isEmpty() } && closedControls.values.all { it.isEmpty() }) return
        val old = readKnowledge()
        val apps = old.apps.toMutableMap()
        for ((pkg, groups) in observed) if (groups.isNotEmpty())
            apps[pkg] = PhoneSkillPageKnowledge.normalized(old.apps[pkg].orEmpty() + groups)
        val controls = old.closedControls.toMutableMap()
        for ((pkg, labels) in closedControls) if (labels.isNotEmpty())
            controls[pkg] = PhoneSkillPageKnowledge.normalizedControls(old.closedControls[pkg].orEmpty() + labels)
        val next = PhoneSkillPageKnowledge.Knowledge(apps, controls)
        if (next == old) return
        val encoded = Json.write(PhoneSkillPageKnowledge.document(next.apps, next.closedControls))
        if (encoded.toByteArray(Charsets.UTF_8).size > PhoneSkillPageKnowledge.MAX_BYTES)
            throw PhoneSkillProblem("limit", "Page knowledge is full.")
        directory(privateRoot)
        atomic(knowledgeFile, encoded)
    }

    private fun readKnowledge(): PhoneSkillPageKnowledge.Knowledge {
        if (!Files.exists(privateRoot, NOFOLLOW_LINKS)) return PhoneSkillPageKnowledge.Knowledge()
        if (!Files.isDirectory(privateRoot, NOFOLLOW_LINKS)) invalidSkill("Invalid page knowledge directory.")
        val path = knowledgeFile
        if (!Files.exists(path, NOFOLLOW_LINKS)) return PhoneSkillPageKnowledge.Knowledge()
        if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) invalidSkill("Invalid page knowledge file.")
        val bytes = ByteBuffer.allocate(PhoneSkillPageKnowledge.MAX_BYTES + 1)
        FileChannel.open(path, READ, NOFOLLOW_LINKS).use { channel ->
            while (bytes.hasRemaining() && channel.read(bytes) >= 0) Unit
        }
        if (bytes.position() > PhoneSkillPageKnowledge.MAX_BYTES) invalidSkill("Page knowledge is too large.")
        return try {
            val text = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes.array(), 0, bytes.position())).toString()
            PhoneSkillPageKnowledge.decode(Json.parseStrict(text))
        } catch (_: Json.JsonException) { invalidSkill("Invalid page knowledge.")
        } catch (_: CharacterCodingException) { invalidSkill("Invalid page knowledge.")
        } catch (_: IllegalArgumentException) { invalidSkill("Invalid page knowledge.")
        } catch (_: IllegalStateException) { invalidSkill("Invalid page knowledge.") }
    }

    fun list(): PhoneSkillListing {
        val names = children(records).map { it.fileName.toString() }
            .filter { it.endsWith(".json") || it.endsWith(".pending") }
            .map { it.substringBeforeLast('.') }.filter(PhoneSkillDocument::validName).distinct()
        val managed = names.sorted().mapNotNull(::load)
        val saved = managed.filter { it.body != null }.map(::saved)
        val archived = managed.filter { it.body == null && it.versions.isNotEmpty() }.map { it.name }
        val legacy = children(skills).mapNotNull { path ->
            val name = path.fileName.toString()
            if (!PhoneSkillDocument.legacyName.matches(name) || !Files.isDirectory(path, NOFOLLOW_LINKS) ||
                !Files.isRegularFile(path.resolve("SKILL.md"), NOFOLLOW_LINKS)) return@mapNotNull null
            mapOf("name" to name, "path" to "skills/" + name + "/SKILL.md")
        }.sortedBy { it.getValue("name") }
        val pending = drafts { name ->
            val index = managed.binarySearchBy(name) { it.name }
            managed.getOrNull(index) ?: load(name)
        }
        return PhoneSkillListing(saved, pending, legacy, archived)
    }

    /** Suppress unconfirmed same-prefix files in the engine provider without adopting their bytes. */
    fun quarantined(accepted: Set<String>): List<String> = children(skills).map { it.fileName.toString() }
        .filter { PhoneSkillDocument.validName(it) && it !in accepted }.sorted()

    fun get(name: String): PhoneSkillSaved = saved(existing(name))

    fun previewImport(markdown: String): PhoneSkillDocument = parseImport(markdown).also {
        // A valid input can still exceed the size limit after adding managed frontmatter.
        PhoneSkillDocument.metadata(it.render("trial", "written", null))
    }

    private fun parseImport(markdown: String) = checked(PhoneSkillDocument.Markdown(markdown, importing = true).document())

    fun importMarkdown(markdown: String): PhoneSkillSaved {
        val document = parseImport(markdown)
        val name = document.name
        val old = load(name)
        if (drafts().any { it.document.name == name } || occupied(name, old))
            throw PhoneSkillProblem("duplicate", "A skill with this name already exists.")
        val status = PhoneSkillStatus()
        val next = Record(name, document.render(status.state, "written", null), status, now(), archive(old))
        return saved(commit(next, previous = null))
    }

    fun putDraft(document: PhoneSkillDocument, from: PhoneSkillOrigin, target: PhoneSkillBase? = null,
        source: String = "learned", script: Map<String, Any?>? = null): PhoneSkillPending {
        val safe = checked(document)
        if (source !in setOf("learned", "written")) invalidSkill("Invalid source.")
        if (target != null && target.name != safe.name) invalidSkill("An update must keep its name.")
        val pending = drafts()
        val prior = target?.draftId?.let { id ->
            pending.firstOrNull { it.id == id }?.takeIf { it.targetSnapshot().fingerprint == target.fingerprint }
                ?: changedSkill()
        }
        val base = if (target != null && prior == null) {
            val original = existing(safe.name)
            if (skillContentFingerprint(original.body!!, original.script) != target.fingerprint ||
                guestHash(safe.name) != skillFingerprint(original.body) ||
                (original.script != null || script != null) &&
                    guestHash(safe.name, "script.json") != scriptHash(original.script)) changedSkill()
            original
        } else null
        if (prior == null && pending.any { it.document.name == safe.name }) changedSkill()
        if (target == null && occupied(safe.name)) changedSkill()
        // A replacement revokes the old review card, which can still be open in another UI.
        val next = PhoneSkillPending(UUID.randomUUID().toString(), safe, from, now(), source,
            prior?.original ?: base?.body,
            prior?.baseFingerprint ?: base?.body?.let { skillContentFingerprint(it, base.script) }, script)
        writeDrafts((listOf(next) + pending.filter { it.id != prior?.id }).take(20))
        return next
    }

    fun accept(id: String, editedSections: Map<String, String>? = null, acceptedFingerprint: String? = null): PhoneSkillSaved {
        val pending = drafts()
        val draft = pending.firstOrNull { it.id == id }
        if (draft == null) {
            val accepted = list().skills.firstOrNull { it.status.lastAccepted == id } ?: changedSkill()
            if (editedSections == null) return accepted
            val sections = checked(accepted.document.copy(sections = editedSections)).sections
            if (sections == accepted.document.sections) return accepted
            // Only a confirmed write whose final I/O failed can continue editing this exact version.
            if (acceptedFingerprint == null || acceptedFingerprint != accepted.readFingerprint) changedSkill()
            return save(accepted.document.name, sections = sections, reportAcceptedWrite = true)
        }
        if (acceptedFingerprint != null) changedSkill()
        val document = checked(if (editedSections == null) draft.document else draft.document.copy(sections = editedSections))
        val old = load(document.name)
        val original = old?.body
        val hash = guestHash(document.name)
        if (draft.baseFingerprint == null) {
            if (original != null || occupied(document.name, old)) changedSkill()
        } else if (original == null || skillContentFingerprint(original, old.script) != draft.baseFingerprint ||
            hash != skillFingerprint(original) || (old.script != null || draft.script != null) &&
                guestHash(document.name, "script.json") != scriptHash(old.script)) {
            changedSkill()
        }
        // An edited procedure no longer describes the compiled sequence that accompanied the card.
        val script = draft.script.takeIf { document.sections == draft.document.sections }
        val status = (if (original == null) PhoneSkillStatus() else old.status).copy(lastAccepted = id, needsRelearn = false)
        val next = Record(document.name, document.render(status.state, draft.source, draft.from), status, now(),
            archive(old), script, legacyScoring = original != null && old.legacyScoring)
        val result = saved(commit(next, hash, scriptHash(old?.script), reportAcceptedWrite = true))
        finishWrite(next, reportAcceptedWrite = true) { writeDrafts(pending.filter { it.id != id }) }
        return result
    }

    fun discard(id: String) {
        val pending = drafts().toMutableList()
        if (pending.removeAll { it.id == id }) writeDrafts(pending)
    }

    fun save(name: String, display: String? = null, description: String? = null, whenToUse: String? = null,
        sections: Map<String, String>? = null, sectionEdits: Map<String, String>? = null,
        reportAcceptedWrite: Boolean = false): PhoneSkillSaved {
        if (sections != null && sectionEdits != null) invalidSkill("sections")
        val old = existing(name)
        val current = saved(old)
        val document = current.document
        // Apply only the fields the user edited to the version current on this worker.
        val updatedSections = sectionEdits?.let { document.sections + it } ?: sections ?: document.sections
        val safe = checked(document.copy(display = display ?: document.display, description = description ?: document.description,
            whenToUse = whenToUse ?: document.whenToUse, sections = updatedSections))
        val body = safe.render(old.status.state, current.source, current.from)
        val hash = guestHash(name)
        if (hash != current.fingerprint) changedSkill()
        if (body == old.body) return current
        val script = old.script.takeIf { safe.sections == document.sections }
        return saved(commit(old.copy(body = body, script = script, updated = now(), versions = archive(old),
            status = old.status.copy(needsRelearn = script != null && old.status.needsRelearn)), hash,
            scriptHash(old.script), reportAcceptedWrite = reportAcceptedWrite))
    }

    fun removeScript(name: String): PhoneSkillSaved = changeScript(existing(name), null)

    fun renameScriptParameter(name: String, parameter: String, newName: String,
        expectedTarget: Map<*, *>? = null): PhoneSkillSaved {
        val old = existing(name)
        val source = old.script ?: if (expectedTarget != null) changedSkill() else invalidSkill("This skill has no replay script.")
        val renamed = try {
            val script = PhoneSkillScript.parse(source)
            if (expectedTarget != null && !script.matchesRenameTarget(parameter, expectedTarget)) changedSkill()
            script.renameParameter(parameter, newName)
        } catch (_: IllegalArgumentException) { invalidSkill("Invalid replay script or parameter name.") }
        return changeScript(old, renamed.toMap())
    }

    private fun changeScript(old: Record, script: Map<String, Any?>?): PhoneSkillSaved {
        val current = saved(old)
        val bodyHash = guestHash(old.name)
        val previousScript = scriptHash(old.script)
        if (bodyHash != current.fingerprint || guestHash(old.name, "script.json") != previousScript) changedSkill()
        if (script == old.script) return current
        return saved(commit(old.copy(script = script, updated = now(), versions = archive(old),
            status = old.status.copy(needsRelearn = script != null && old.status.needsRelearn)), bodyHash, previousScript))
    }

    fun setEnabled(name: String, on: Boolean): PhoneSkillSaved {
        val old = existing(name)
        return changeStatus(old, old.currentStatus().enable(on))
    }

    /** Replace only a proven program, after its original use and any natural use were scored. */
    fun repairScript(read: PhoneSkillReadStamp, script: PhoneSkillScript): PhoneSkillSaved {
        val old = existing(read.name)
        val current = saved(old)
        if (current.readFingerprint != read.fingerprint) changedSkill()
        val previous = old.script?.let { PhoneSkillScript.parse(it) } ?: changedSkill()
        if (previous.revision == Int.MAX_VALUE || script.revision != previous.revision + 1) changedSkill()
        val bodyHash = guestHash(read.name)
        val previousScript = scriptHash(old.script)
        if (bodyHash != current.fingerprint || guestHash(read.name, "script.json") != previousScript) changedSkill()
        return saved(commit(old.copy(script = script.toMap(), status = old.status.copy(needsRelearn = false),
            updated = now(), versions = archive(old)),
            bodyHash, previousScript))
    }

    fun record(name: String, outcome: String, expectedDocument: PhoneSkillDocument? = null,
        expectedReadFingerprint: String? = null, needsRelearn: Boolean = false): PhoneSkillResult {
        val old = existing(name)
        val current = saved(old)
        if (expectedDocument != null && current.document != expectedDocument ||
            expectedReadFingerprint != null && current.readFingerprint != expectedReadFingerprint) changedSkill()
        val status = current.status.record(outcome).copy(needsRelearn = current.status.needsRelearn || needsRelearn)
        val skill = changeStatus(old, status)
        val change = when {
            status.state == old.status.state -> null
            status.state == "suspended" -> "suspended"
            else -> "promoted"
        }
        return PhoneSkillResult(skill, change)
    }

    private fun changeStatus(old: Record, next: PhoneSkillStatus): PhoneSkillSaved {
        val current = saved(old)
        if (current.status == next) return current
        return saved(commit(old.copy(body = current.document.render(next.state, current.source, current.from),
            status = next, updated = now(), legacyScoring = false), current.fingerprint, statusOnly = true))
    }

    fun restore(name: String): PhoneSkillSaved = restore(name, null)

    fun restore(name: String, expectedVersion: Long?): PhoneSkillSaved {
        val old = load(name) ?: changedSkill()
        val head = old.versions.firstOrNull()
        // A detail row refers to the live skill and the archive it displayed before this request.
        if (expectedVersion != null && (old.body == null || head?.at != expectedVersion)) changedSkill()
        val version = head ?: invalidSkill("There is no previous version.")
        val (doc, source, from) = unpack(version.body)
        val body = checked(doc).render(old.status.state, source, from)
        val rest = old.copy(versions = old.versions.drop(1))
        val hash = guestHash(name)
        if (hash != null && hash != old.body?.let(::skillFingerprint)) changedSkill()
        return saved(commit(rest.copy(body = body, script = version.script, updated = now(), versions = archive(rest, after = version.at),
            status = old.status.copy(needsRelearn = false)), hash, scriptHash(old.script), stateBeforeCommit = true))
    }

    fun delete(name: String) {
        if (PhoneSkillDocument.legacyName.matches(name)) {
            val dir = skillDir(name)
            if (!Files.exists(dir, NOFOLLOW_LINKS)) return
            val md = dir.resolve("SKILL.md")
            if (Files.isRegularFile(md, NOFOLLOW_LINKS)) archiveLegacy(name, md)
            // These are the only files the former installers owned. Leave unrelated files alone.
            for (file in listOf("SKILL.md", "route.json", "revision.json")) Files.deleteIfExists(dir.resolve(file))
            removeEmpty(dir)
            return
        }
        val old = load(name) ?: changedSkill()
        if (old.body == null) return
        drafts() // Clear a completed accept receipt before deleting its published skill.
        commit(old.copy(body = null, script = null, updated = now(), versions = archive(old)), guestHash(name), scriptHash(old.script))
    }

    private fun archiveLegacy(name: String, path: Path) {
        // The old installer capped documents at 32 KiB. Bound an externally enlarged file too.
        val buffer = ByteArray(32 * 1024 + 1)
        var size = 0
        Files.newInputStream(path, NOFOLLOW_LINKS).use { input ->
            while (size < buffer.size) {
                val n = input.read(buffer, size, buffer.size - size)
                if (n < 0) break
                size += n
            }
        }
        val text = String(buffer, 0, minOf(size, buffer.size - 1), Charsets.UTF_8).replace("\r\n", "\n")
        val split = if (text.startsWith("---\n")) text.indexOf("\n---\n", 4) else -1
        val description = if (split == -1) "" else text.substring(4, split).lineSequence()
            .firstOrNull { it.startsWith("description:") }?.substringAfter(':')?.trim().orEmpty()
        val body = if (split == -1) text else text.substring(split + 5)
        val safe = buildString {
            append("---\nname: ").append(name).append("\ndescription: ").append(Json.write(cleanLegacy(description)))
            append("\ndisable-model-invocation: true\nuser-invocable: true\n---\n").append(cleanLegacy(body))
            if (size == buffer.size) append("\n[…]\n")
        }
        val dir = directory(directory(skills.resolve(".archive")).resolve(name))
        val prior = children(dir).mapNotNull { p ->
            p.fileName.toString().takeIf { it.endsWith(".md") }?.dropLast(3)?.toLongOrNull()
        }.sortedDescending()
        val latest = prior.firstOrNull()?.let { dir.resolve(it.toString() + ".md") }
        if (latest != null && Files.isRegularFile(latest, NOFOLLOW_LINKS) && fileHash(latest) == skillFingerprint(safe)) return
        val at = maxOf(now(), (prior.firstOrNull() ?: -1) + 1)
        atomic(dir.resolve(at.toString() + ".md"), safe)
        for (expired in prior.drop(4)) Files.delete(dir.resolve(expired.toString() + ".md"))
    }

    private fun checked(document: PhoneSkillDocument): PhoneSkillDocument {
        if (!PhoneSkillDocument.validName(document.name)) invalidSkill("Invalid skill name.")
        val safe = clean(document)
        if (safe.name != document.name) invalidSkill("Invalid skill name.")
        return safe
    }

    private fun unpack(body: String): Triple<PhoneSkillDocument, String, PhoneSkillOrigin?> {
        val input = PhoneSkillDocument.Markdown(body)
        val metadata = input.metadata
        val source = metadata["source"]?.takeIf { it == "learned" || it == "written" } ?: invalidSkill("Invalid source.")
        return Triple(input.document(), source, metadata["learned-from"]?.let(PhoneSkillOrigin::parse))
    }

    private fun saved(record: Record): PhoneSkillSaved {
        val body = record.body ?: changedSkill()
        val (document, source, from) = unpack(body)
        return PhoneSkillSaved(document, source, from, record.currentStatus(), record.updated,
            record.versions.map { it.at }, skillFingerprint(body), record.script)
    }

    private fun existing(name: String) = load(name)?.takeIf { it.body != null } ?: changedSkill()

    private fun archive(old: Record?, after: Long = old?.versions?.firstOrNull()?.at ?: -1): List<Version> {
        if (old?.body == null) return old?.versions.orEmpty()
        val at = maxOf(now(), after + 1)
        return (listOf(Version(at, old.body, old.script)) + old.versions).take(5)
    }

    private fun occupied(name: String, old: Record? = load(name)): Boolean {
        if (old?.body != null) return true
        val dir = skillDir(name)
        // Reclaim only the exact derived mirror of this confirmed deletion.
        if (old != null && Files.exists(dir, NOFOLLOW_LINKS)) {
            val mirror = dir.resolve(".state.json")
            if (Files.isRegularFile(mirror, NOFOLLOW_LINKS) && children(dir).singleOrNull() == mirror &&
                fileHash(mirror) == skillFingerprint(stateMirror(old)))
                Files.delete(mirror)
            removeEmpty(dir)
        }
        return Files.exists(dir, NOFOLLOW_LINKS)
    }

    private fun drafts(lookup: (String) -> Record? = ::load): List<PhoneSkillPending> {
        val path = pendingFile
        if (!Files.exists(path, NOFOLLOW_LINKS)) return emptyList()
        val rows = Json.parseStrict(read(path), maxDepth = RECORD_DEPTH) as List<*>
        val oldest = now() - 30L * 24 * 60 * 60 * 1000
        val current = rows.mapNotNull { value ->
            val row = value as Map<*, *>
            val at = row["createdAt"] as Long
            if (at <= oldest) return@mapNotNull null
            val (document, source, from) = unpack(row["body"] as String)
            val id = row["id"] as String
            if (lookup(document.name)?.status?.lastAccepted == id) return@mapNotNull null
            PhoneSkillPending(id, document, from ?: invalidSkill("Missing task origin."), at, source,
                row["original"] as String?, row["baseFingerprint"] as String?, script(row["script"]))
        }.take(20)
        if (rows.size != current.size) writeDrafts(current)
        return current
    }

    private fun writeDrafts(rows: List<PhoneSkillPending>) {
        // The stored rendering includes the actual source, origin and update state.
        val stored = rows.map { draft ->
            val rendered = draft.body
            unpack(rendered)
            draft.disk(rendered)
        }
        atomic(pendingFile, Json.write(stored))
    }

    private fun load(name: String): Record? {
        if (!PhoneSkillDocument.validName(name)) invalidSkill("Invalid skill name.")
        val pending = records.resolve(name + ".pending")
        if (Files.exists(pending, NOFOLLOW_LINKS)) {
            val staged = decode(name, pending)
            if (publish(staged)) return staged.copy(previous = null, previousScript = null, statusOnly = false)
        }
        val path = records.resolve(name + ".json")
        return if (Files.exists(path, NOFOLLOW_LINKS)) decode(name, path) else null
    }

    private fun decode(name: String, path: Path): Record {
        val row = Json.parseStrict(read(path), maxDepth = RECORD_DEPTH) as Map<*, *>
        val s = row["status"] as Map<*, *>
        val scored = (s["scored"] as List<*>).map { it as String }
        val status = PhoneSkillStatus(s["state"] as String, s["uses"] as Long,
            (s["recent"] as List<*>).map { it as String }, s["proven"] as Boolean,
            scored, s["lastAccepted"] as String?,
            s["suspensionReason"] as String?, s["needsRelearn"] == true)
        val versions = (row["versions"] as List<*>).map {
            val item = it as Map<*, *>
            Version(item["at"] as Long, item["body"] as String, script(item["script"]))
        }
        return Record(name, row["body"] as String?, status, row["updated"] as Long, versions,
            script(row["script"]), row["previous"] as String?, row["previousScript"] as String?, row["statusOnly"] == true,
            legacyScoring = s["scoringVersion"] != 1L)
    }

    private fun commit(next: Record, previous: String?, previousScript: String? = null, statusOnly: Boolean = false,
        stateBeforeCommit: Boolean = false, reportAcceptedWrite: Boolean = false): Record {
        // Validate before even a restore's derived sidecar or a staged record can change.
        next.body?.let(::unpack)
        val staged = next.copy(previous = previous, previousScript = previousScript, statusOnly = statusOnly)
        // A restore retry must not choose another version after reporting a mirror failure.
        if (stateBeforeCommit) projectState(staged)
        atomic(records.resolve(next.name + ".pending"), Json.write(staged.disk()))
        if (!publish(staged)) changedSkill()
        if (!stateBeforeCommit) finishWrite(next, reportAcceptedWrite) { projectState(staged) }
        return next
    }

    private inline fun finishWrite(record: Record, reportAcceptedWrite: Boolean, write: () -> Unit) {
        try {
            write()
        } catch (error: IOException) {
            if (!reportAcceptedWrite) throw error
            throw AcceptedSkillWriteException(saved(record).readFingerprint, error)
        }
    }

    private fun publish(record: Record): Boolean {
        val pending = records.resolve(record.name + ".pending")
        if (record.statusOnly) {
            // State is native-owned. An independently edited or unlinked guest document cannot
            // veto a suspension and must not be replaced by our mirror. Never follow a guest link.
            val dir = skills.resolve(record.name)
            if (Files.isDirectory(dir, NOFOLLOW_LINKS)) {
                val md = dir.resolve("SKILL.md")
                if (Files.isRegularFile(md, NOFOLLOW_LINKS) && fileHash(md) == record.previous &&
                    skillFingerprint(record.body!!) != record.previous) atomic(md, record.body)
            }
            finish(record, pending)
            return true
        }
        val dir = skillDir(record.name)
        val actual = guestHash(record.name)
        val desired = record.body?.let(::skillFingerprint)
        val managesScript = record.script != null || record.previousScript != null
        val actualScript = if (managesScript) guestHash(record.name, "script.json") else null
        val desiredScript = scriptHash(record.script)
        if (actual != desired && actual != record.previous ||
            actualScript != desiredScript && actualScript != record.previousScript) {
            // The previous private record is intact. Keep the foreign edit and retire this proposal.
            Files.delete(pending)
            return false
        }
        val archive = skills.resolve(".archive")
        val versionsDir = if (record.versions.isNotEmpty() || Files.exists(archive.resolve(record.name), NOFOLLOW_LINKS))
            directory(directory(archive).resolve(record.name)) else null
        if (versionsDir != null) {
            for (version in record.versions) {
                val path = versionsDir.resolve(version.at.toString() + ".md")
                if (!Files.isRegularFile(path, NOFOLLOW_LINKS) || fileHash(path) != skillFingerprint(version.body))
                    atomic(path, version.body)
                val scriptPath = versionsDir.resolve(version.at.toString() + ".script.json")
                if (version.script == null) Files.deleteIfExists(scriptPath)
                else if (!Files.isRegularFile(scriptPath, NOFOLLOW_LINKS) || fileHash(scriptPath) != scriptHash(version.script))
                    atomic(scriptPath, Json.write(version.script))
            }
        }
        if (record.body == null) {
            if (Files.exists(dir, NOFOLLOW_LINKS)) {
                Files.deleteIfExists(dir.resolve("SKILL.md"))
                if (managesScript) Files.deleteIfExists(dir.resolve("script.json"))
            }
        } else {
            directory(dir)
            if (actual != desired) atomic(dir.resolve("SKILL.md"), record.body)
            if (managesScript) {
                if (record.script == null) Files.deleteIfExists(dir.resolve("script.json"))
                else if (actualScript != desiredScript) atomic(dir.resolve("script.json"), Json.write(record.script))
            }
        }
        finish(record, pending)
        // Prune expired mirrors only after the new private record has committed.
        if (versionsDir != null) {
            try {
                val retained = record.versions.map { it.at }
                for (path in children(versionsDir)) {
                    val file = path.fileName.toString()
                    val at = when {
                        file.endsWith(".md") -> file.removeSuffix(".md").toLongOrNull()
                        file.endsWith(".script.json") -> file.removeSuffix(".script.json").toLongOrNull()
                        else -> null
                    }
                    if (at != null && at !in retained)
                        Files.delete(path)
                }
            } catch (_: IOException) {
                // Cleanup must not report a committed restore as failed. Later ordinary
                // publications can prune these extra mirrors after the obstacle is removed.
            } catch (_: DirectoryIteratorException) {
                // Directory iteration wraps its I/O failures; defer this cleanup too.
            }
        }
        return true
    }

    /** Recovery never needs this derived sidecar; an archived restore may leave it absent. */
    private fun projectState(record: Record) {
        val dir = skills.resolve(record.name)
        if (!Files.isDirectory(dir, NOFOLLOW_LINKS)) return
        if (record.body == null) {
            Files.deleteIfExists(dir.resolve(".state.json"))
            removeEmpty(dir)
        } else {
            atomic(dir.resolve(".state.json"), stateMirror(record))
        }
    }

    private fun stateMirror(record: Record) = Json.write(record.status.toMap().filterKeys { it != "lastAccepted" })

    private fun finish(record: Record, pending: Path) {
        atomic(records.resolve(record.name + ".json"), Json.write(record.copy(previous = null, previousScript = null, statusOnly = false).disk()))
        Files.delete(pending)
    }

    private fun skillDir(name: String): Path {
        val path = skills.resolve(name)
        if (Files.exists(path, NOFOLLOW_LINKS) && !Files.isDirectory(path, NOFOLLOW_LINKS))
            invalidSkill("Invalid skill directory.")
        return path
    }

    private fun guestHash(name: String, file: String = "SKILL.md"): String? {
        val path = skillDir(name).resolve(file)
        if (!Files.exists(path, NOFOLLOW_LINKS)) return null
        if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) invalidSkill("Invalid skill file.")
        return fileHash(path)
    }

    @Suppress("UNCHECKED_CAST")
    private fun script(value: Any?) = value as Map<String, Any?>?

    private fun scriptHash(script: Map<String, Any?>?) = script?.let { skillFingerprint(Json.write(it)) }

    private fun fileHash(path: Path): String {
        val digest = MessageDigest.getInstance("SHA-256")
        Files.newInputStream(path, NOFOLLOW_LINKS).use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().toHexString()
    }

    private fun children(path: Path): List<Path> = Files.newDirectoryStream(path).use { it.toList() }

    private fun directory(path: Path): Path {
        if (!Files.exists(path, NOFOLLOW_LINKS)) Files.createDirectory(path)
        if (!Files.isDirectory(path, NOFOLLOW_LINKS)) invalidSkill("Invalid skill directory.")
        return path
    }

    private fun removeEmpty(path: Path) {
        try { Files.delete(path) } catch (_: DirectoryNotEmptyException) { /* Another file belongs to its writer. */ }
    }

    private fun read(path: Path): String = Files.newInputStream(path, NOFOLLOW_LINKS).bufferedReader().use { it.readText() }

    private fun atomic(path: Path, value: String) {
        val temp = Files.createTempFile(path.parent, ".publish-", ".tmp")
        try {
            FileChannel.open(temp, WRITE, NOFOLLOW_LINKS).use { channel ->
                val bytes = ByteBuffer.wrap(value.toByteArray(Charsets.UTF_8))
                while (bytes.hasRemaining()) channel.write(bytes)
                channel.force(true)
            }
            Files.move(temp, path, ATOMIC_MOVE, REPLACE_EXISTING)
        } finally {
            Files.deleteIfExists(temp)
        }
    }

    companion object {
        // Script depth 16 plus the record -> versions -> version -> script wrapper.
        private const val RECORD_DEPTH = 19
    }
}
