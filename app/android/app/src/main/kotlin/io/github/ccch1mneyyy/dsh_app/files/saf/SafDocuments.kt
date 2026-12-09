package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FileNotFoundException
import java.nio.file.FileAlreadyExistsException
import java.util.Locale

/** Framework-free document callbacks. Every operation shares the runtime's admission gate. */
class SafDocuments(
    private val resolver: SafPathResolver,
    private val state: SafShareState,
    private val rootSafe: () -> Boolean,
    private val invalidated: (String) -> Unit = {},
    private val mimeTypeFromExtension: (String) -> String? = { null },
) {
    private val posix get() = resolver.posix
    private val permissions = SafPermissionStore()

    fun roots(): List<SafScope> = SafScope.entries.filter { scope ->
        try {
            state.withAccess(scope.id, rootSafe) {
                val root = rootStat()
                if (scope == SafScope.WORKSPACE) ensureWorkspace()
                val directory = resolver.resolve(SafDocumentId.of(scope))
                rootUnchanged(root) && directory.stat.kind == SafNodeKind.DIRECTORY
            }
        } catch (_: Exception) { false }
    }

    fun query(id: String, access: SafDocumentAccess): SafDocumentInfo = withDocument(id, access, READ) { document ->
        information(resolver.entry(document), access)
    }

    fun children(id: String, access: SafDocumentAccess): List<SafDocumentInfo> = withDocument(id, access, READ) { parent ->
        val directory = resolver.resolve(parent)
        authorize(access, directory, READ)
        if (directory.stat.kind != SafNodeKind.DIRECTORY) throw FileNotFoundException("Document is not a directory")
        val result = ArrayList<SafDocumentInfo>()
        val generation = state.generation(parent.scope.id)
        for (name in posix.list(directory.file)) {
            state.withAccess(parent.scope.id, rootSafe, generation) {}
            val child = try { parent.child(name) } catch (_: IllegalArgumentException) { continue }
            if (resolver.isHidden(child)) continue
            try {
                val entry = resolver.entry(child)
                if (entry.file.parentFile != directory.file) throw SecurityException("Parent document changed")
                result += information(entry, access, listed = true)
            } catch (_: FileNotFoundException) { /* A child may disappear while the guest is running. */ }
        }
        result
    }

    fun create(parentId: String, mimeType: String, name: String, access: SafDocumentAccess): String =
        withDocument(parentId, access, WRITE) { parent ->
            operations(access, parent.scope).create(parent, name, mimeType == DIRECTORY_MIME).toString()
        }

    fun delete(id: String, access: SafDocumentAccess) = withDocument(id, access, WRITE) { document ->
        operations(access, document.scope).delete(document)
    }

    fun rename(id: String, name: String, access: SafDocumentAccess): String = withDocument(id, access, WRITE) { document ->
        operations(access, document.scope).rename(document, name).toString()
    }

    fun move(id: String, sourceParent: String, targetParent: String, access: SafDocumentAccess): String =
        withDocument(id, access, WRITE) { document ->
            val source = SafDocumentId.parse(sourceParent)
            val target = SafDocumentId.parse(targetParent)
            require(document.scope == source.scope && document.scope == target.scope) { "Cannot move between document scopes" }
            require(document.parent() == source) { "Source is not a child of the supplied parent" }
            access.require(target, WRITE)
            operations(access, document.scope).move(document, target).toString()
        }

    fun copy(id: String, targetParent: String, access: SafDocumentAccess): String = withDocument(id, access, READ) { document ->
        val target = SafDocumentId.parse(targetParent)
        require(document.scope == target.scope) { "Cannot copy between document scopes" }
        access.require(target, WRITE)
        operations(access, document.scope).copy(document, target).toString()
    }

    fun isChild(parent: String, id: String): Boolean {
        val parentId = SafDocumentId.parse(parent)
        val document = SafDocumentId.parse(id)
        return state.withAccess(parentId.scope.id, rootSafe) {
            resolver.isChildDocument(parentId, document)
        }
    }

    fun open(
        id: String,
        modeString: String,
        access: SafDocumentAccess,
        openHandle: (File, SafOpenMode, SafStat) -> SafFileHandle,
    ): SafDocumentStream {
        val mode = SafOpenMode.parse(modeString)
        val flags = when (mode) {
            SafOpenMode.READ -> READ
            SafOpenMode.READ_WRITE, SafOpenMode.READ_WRITE_TRUNCATE -> READ or WRITE
            else -> WRITE
        }
        return withDocument(id, access, flags) { document ->
            val root = rootStat()
            val entry = resolver.entry(document)
            access.require(entryId(entry), flags)
            val initial = try { resolver.resolve(document) } catch (error: FileNotFoundException) {
                if (!mode.writable || entry.stat?.kind != SafNodeKind.SYMLINK) throw error
                null
            }
            if (initial != null) authorize(access, initial, flags)
            var handle: SafFileHandle? = null
            fun checkGrant(path: String) {
                access.require(document, flags)
                access.require(SafDocumentAccess.target(document.scope, path), flags)
            }
            fun checkHandle(opened: SafFileHandle, expected: SafStat, path: String) {
                if (!rootUnchanged(root)) throw SecurityException("The runtime root has changed")
                if (!opened.stat().sameNode(expected)) throw SecurityException("Document changed while opening")
                checkGrant(path)
            }
            fun prepareHandle(file: File, expected: SafStat, path: String): SafFileHandle {
                checkGrant(path)
                val opened = openHandle(file, mode, expected)
                handle = opened
                checkHandle(opened, expected, path)
                if (mode.writable && SafPermissionPolicy.needsContent(path) && !opened.canReadPrefix) {
                    throw FileNotFoundException("Document header cannot be read for executable permission repair")
                }
                if (mode.writable && !mode.preserve) {
                    val inherited = opened.stat().permissionBits
                    opened.truncate(0)
                    if (opened.stat().permissionBits != inherited) opened.chmod(inherited)
                }
                return opened
            }
            try {
                val node = if (mode.writable) {
                    operations(access, document.scope, flags).prepareWrite(document, mode) { file, expected, path ->
                        prepareHandle(file, expected, path)
                    }
                } else initial!!
                if (node.stat.kind != SafNodeKind.REGULAR) throw FileNotFoundException("Document is not a regular file")
                if (mode.writable && (node.poolObject || node.poolLink != null)) {
                    throw SecurityException("A shared link object cannot be opened for writing")
                }
                val opened = handle?.also { checkHandle(it, node.stat, node.guestPath) }
                    ?: prepareHandle(node.file, node.stat, node.guestPath)
                SafDocumentStream(state, document.scope, state.generation(document.scope.id), rootSafe,
                    { checkGrant(node.guestPath) }, { rootUnchanged(root) && nodeUnchanged(node) }, opened, mode, node.guestPath)
            } catch (error: Throwable) {
                runCatching { handle?.close() }.exceptionOrNull()?.let(error::addSuppressed)
                throw error
            }
        }
    }

    private fun information(entry: SafEntry, access: SafDocumentAccess, listed: Boolean = false): SafDocumentInfo {
        val stat = entry.stat ?: throw FileNotFoundException(entry.id.toString())
        val canonicalEntry = entryId(entry)
        if (!listed) access.require(canonicalEntry, READ)
        val target = when (stat.kind) {
            SafNodeKind.REGULAR, SafNodeKind.DIRECTORY ->
                SafResolved(entry.id, entry.file, stat, null, guestPath(entry.file))
            SafNodeKind.SYMLINK -> try { resolver.resolve(entry.id) }
                catch (_: FileNotFoundException) { null } catch (_: SecurityException) { null }
            else -> null
        }
        val targetId = try { target?.let { SafDocumentAccess.target(entry.id.scope, it.guestPath) } }
            catch (_: IllegalArgumentException) { null }
        val readable = target != null && target.stat.kind in setOf(SafNodeKind.REGULAR, SafNodeKind.DIRECTORY) &&
            allowed(access, entry.id, READ) && targetId != null &&
            (targetId == entry.id || allowed(access, targetId, READ))
        val directory = readable && target?.stat?.kind == SafNodeKind.DIRECTORY
        val entryWritable = allowed(access, entry.id, WRITE) &&
            (canonicalEntry == entry.id || allowed(access, canonicalEntry, WRITE))
        val targetWritable = readable && entryWritable && targetId != null &&
            (targetId == entry.id || targetId == canonicalEntry || allowed(access, targetId, WRITE))
        val mutable = !protected(entry)
        val shown = if (readable) target!!.stat else stat
        val name = entry.id.segments.lastOrNull() ?: entry.id.scope.id
        return SafDocumentInfo(
            id = entry.id.toString(), name = name,
            mimeType = if (directory) DIRECTORY_MIME else
                mimeTypeFromExtension(name.substringAfterLast('.', "").lowercase(Locale.ROOT))
                    ?.takeIf { it.isNotBlank() } ?: BINARY_MIME,
            directory = directory, size = if (directory) 0 else shown.size, modifiedAtMs = shown.modifiedAtMs,
            readable = readable, writable = targetWritable && target?.stat?.kind == SafNodeKind.REGULAR,
            canDelete = mutable && entryWritable, canRename = mutable && entryWritable, canMove = mutable && entryWritable,
            canCopy = mutable && readable && (target?.stat?.kind == SafNodeKind.REGULAR || stat.kind == SafNodeKind.DIRECTORY),
            canCreate = directory && targetWritable,
        )
    }

    private fun protected(entry: SafEntry): Boolean = entry.id.isRoot || resolver.isHidden(entry.id) ||
        entry.file == resolver.rootfs || entry.file == File(resolver.rootfs, "root") ||
        entry.file == resolver.scopeRoot(SafScope.WORKSPACE)

    private fun operations(access: SafDocumentAccess, scope: SafScope, writeFlags: Int = WRITE): SafFileOps {
        val generation = state.generation(scope.id)
        return SafFileOps(resolver, permissions,
            invalidated = { id, path -> SafDocumentRevocations.affectedIds(id, path).forEach(invalidated) },
            checkActive = { state.withAccess(scope.id, rootSafe, generation) {} },
            authorize = { id, write -> access.require(id, if (write) writeFlags else READ) },
        )
    }

    private fun <T> withDocument(id: String, access: SafDocumentAccess, flags: Int, action: (SafDocumentId) -> T): T {
        val document = SafDocumentId.parse(id)
        return state.withAccess(document.scope.id, rootSafe) {
            access.require(document, flags)
            action(document)
        }
    }

    private fun authorize(access: SafDocumentAccess, node: SafResolved, flags: Int) =
        access.require(SafDocumentAccess.target(node.id.scope, node.guestPath), flags)

    private fun allowed(access: SafDocumentAccess, id: SafDocumentId, flags: Int): Boolean = try {
        access.require(id, flags)
        true
    } catch (_: SecurityException) { false }

    private fun entryId(entry: SafEntry): SafDocumentId = SafDocumentAccess.target(entry.id.scope, guestPath(entry.file))

    private fun guestPath(file: File): String {
        val root = resolver.rootfs.toPath()
        val path = file.toPath()
        if (!path.startsWith(root)) throw SecurityException("Outside the guest root")
        return "/" + root.relativize(path).joinToString("/")
    }

    private fun rootStat(): SafStat {
        val root = posix.lstat(resolver.rootfs) ?: throw FileNotFoundException("Runtime root does not exist")
        if (root.kind != SafNodeKind.DIRECTORY) throw SecurityException("Runtime root is not a real directory")
        return root
    }

    private fun rootUnchanged(expected: SafStat): Boolean = try {
        posix.lstat(resolver.rootfs)?.sameNode(expected) == true
    } catch (_: Exception) { false }

    private fun nodeUnchanged(node: SafResolved): Boolean = try {
        posix.lstat(node.file)?.sameNode(node.stat) == true
    } catch (_: Exception) { false }

    private fun ensureWorkspace() {
        for (directory in listOf(File(resolver.rootfs, "root"), resolver.scopeRoot(SafScope.WORKSPACE))) {
            if (posix.lstat(directory) == null) {
                try { posix.mkdir(directory, SafPermissionPolicy.DIRECTORY) }
                catch (_: FileAlreadyExistsException) { /* A guest mkdir may have won the race. */ }
            }
            if (posix.lstat(directory)?.kind != SafNodeKind.DIRECTORY) throw SecurityException("Workspace anchor is not a real directory")
        }
    }

    companion object {
        const val DIRECTORY_MIME = "vnd.android.document/directory"
        const val BINARY_MIME = "application/octet-stream"
        private const val READ = SafDocumentAccess.READ
        private const val WRITE = SafDocumentAccess.WRITE
    }
}
