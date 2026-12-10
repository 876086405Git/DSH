package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Path
import java.util.UUID

/** Filesystem operations use resolved parents and never recurse through a link. */
class SafFileOps(
    val resolver: SafPathResolver,
    val permissions: SafPermissionStore = SafPermissionStore(),
    private val invalidated: (SafDocumentId, String) -> Unit = { _, _ -> },
    private val checkActive: () -> Unit = {},
    private val authorize: (SafDocumentId, Boolean) -> Unit = { _, _ -> },
) {
    private val posix get() = resolver.posix
    private data class Created(val file: File, val stat: SafStat)

    fun delete(id: SafDocumentId) {
        val entry = resolver.requireMutableEntry(id)
        checkEntry(entry, write = true)
        preflightDelete(id, entry, entry.file)
        deleteEntry(id, entry, entry.file)
    }

    /** Verify the entire subtree has representable, mutable entries before unlinking any sibling. */
    private fun preflightDelete(id: SafDocumentId, entry: SafEntry, boundary: File) {
        checkActive()
        requireWithin(entry.file, boundary)
        val stat = entry.stat ?: throw FileNotFoundException(id.toString())
        if (stat.kind == SafNodeKind.DIRECTORY) {
            for (name in posix.list(entry.file)) {
                val child = id.child(name)
                preflightDelete(child, resolver.requireMutableEntry(child), boundary)
            }
        }
    }

    private fun deleteEntry(id: SafDocumentId, entry: SafEntry, boundary: File) {
        checkActive()
        requireWithin(entry.file, boundary)
        val stat = entry.stat ?: throw FileNotFoundException(id.toString())
        if (stat.kind == SafNodeKind.DIRECTORY) {
            for (name in posix.list(entry.file)) {
                val child = id.child(name)
                deleteEntry(child, resolver.requireMutableEntry(child), boundary)
            }
            checkActive()
            remember(entry)
            posix.rmdir(entry.file)
        } else {
            remember(entry)
            posix.unlink(entry.file)
        }
        invalidated(id, guestPath(entry.file))
    }

    fun create(parent: SafDocumentId, name: String, directory: Boolean): SafDocumentId {
        val id = parent.child(name)
        val parentNode = resolver.resolve(parent)
        checkTarget(parentNode, write = true)
        require(parentNode.stat.kind == SafNodeKind.DIRECTORY) { "Parent is not a directory" }
        createEntry(id, parentNode.file, directory)
        return id
    }

    private fun createEntry(id: SafDocumentId, parent: File, directory: Boolean) {
        val entry = resolver.entry(id, allowMissing = true)
        requireParent(entry.file, parent)
        require(!resolver.isProtected(id)) { "Protected document" }
        if (entry.stat != null) {
            if (directory || entry.stat.kind != SafNodeKind.SYMLINK || !dangling(id)) {
                throw FileAlreadyExistsException(id.toString())
            }
            replaceLink(entry, null, preserve = false)
        } else {
            val path = guestPath(entry.file)
            val mode = SafPermissionPolicy.mode(path, directory, permissions.mode(path, directory))
            checkActive()
            if (directory) posix.mkdir(entry.file, mode) else posix.createFile(entry.file, mode)
        }
    }

    /** Materialize only the guest name; the shared object is always opened read-only. */
    fun prepareWrite(
        id: SafDocumentId,
        mode: SafOpenMode,
        beforePublish: (File, SafStat, String) -> Unit = { _, _, _ -> },
    ): SafResolved {
        require(mode.writable) { "Read mode does not prepare a write" }
        val entry = resolver.entry(id)
        checkEntry(entry, write = true)
        val node = try { resolver.resolve(id) } catch (error: FileNotFoundException) {
            if (entry.stat?.kind != SafNodeKind.SYMLINK) throw error
            val mutable = resolver.requireMutableEntry(id)
            if (mutable.file != entry.file || mutable.stat?.sameNode(entry.stat) != true) {
                throw SecurityException("Document changed")
            }
            return publishLink(id, entry, null, preserve = false, beforePublish)
        }
        require(node.stat.kind == SafNodeKind.REGULAR) { "Document is not a regular file" }
        checkTarget(node, write = true)
        if (node.poolLink != null) {
            val link = node.poolLink.file
            val stat = posix.lstat(link) ?: throw FileNotFoundException(id.toString())
            if (stat.kind != SafNodeKind.SYMLINK) throw FileNotFoundException("Document changed")
            checkEntry(SafEntry(id, link, stat), write = true)
            return publishLink(id, SafEntry(id, link, stat), node, mode.preserve, beforePublish)
        }
        return node
    }

    fun rename(id: SafDocumentId, name: String): SafDocumentId {
        val parentId = id.parent() ?: throw SecurityException("Cannot rename a document root")
        val source = resolver.requireMutableEntry(id)
        checkEntry(source, write = true)
        val destinationId = parentId.child(name)
        if (id == destinationId) return id
        val parent = resolver.resolve(parentId)
        requireParent(source.file, parent.file)
        return moveEntry(source, parent.file, destinationId, replace = false)
    }

    fun move(id: SafDocumentId, targetParent: SafDocumentId, name: String = id.segments.last(), replace: Boolean = false): SafDocumentId {
        require(id.scope == targetParent.scope) { "Cannot move between document scopes" }
        val source = resolver.requireMutableEntry(id)
        checkEntry(source, write = true)
        val destinationId = targetParent.child(name)
        if (id == destinationId) return id
        val parent = resolver.resolve(targetParent)
        checkTarget(parent, write = true)
        require(parent.stat.kind == SafNodeKind.DIRECTORY) { "Target is not a directory" }
        return moveEntry(source, parent.file, destinationId, replace)
    }

    private fun moveEntry(source: SafEntry, parent: File, destinationId: SafDocumentId, replace: Boolean): SafDocumentId {
        val destination = resolver.entry(destinationId, allowMissing = true)
        requireParent(destination.file, parent)
        require(!resolver.isProtected(destinationId)) { "Protected document" }
        checkDestination(source, destination, parent, replace)
        val retired = snapshotEntries(source.id, source.file)
        if (destination.stat != null) remember(destination)
        for (entry in retired) remember(entry)
        checkActive()
        posix.rename(source.file, destination.file, replace)
        for (entry in retired) invalidated(entry.id, guestPath(entry.file))
        val published = resolver.entry(destinationId)
        if (published.file != destination.file || source.stat?.let { published.stat?.sameNode(it) } != true) {
            throw SecurityException("Moved document changed")
        }
        applyTree(published.file, destination.file)
        return destinationId
    }

    private fun snapshotEntries(id: SafDocumentId, boundary: File): List<SafEntry> {
        val result = ArrayList<SafEntry>()
        fun visit(document: SafDocumentId) {
            checkActive()
            val entry = resolver.entry(document)
            requireWithin(entry.file, boundary)
            result += entry
            if (entry.stat?.kind == SafNodeKind.DIRECTORY) {
                for (name in posix.list(entry.file)) {
                    val child = try { document.child(name) } catch (_: IllegalArgumentException) { continue }
                    visit(child)
                }
            }
        }
        visit(id)
        return result
    }

    fun copy(id: SafDocumentId, targetParent: SafDocumentId, name: String = id.segments.last()): SafDocumentId {
        require(id.scope == targetParent.scope) { "Cannot copy between document scopes" }
        val source = resolver.entry(id)
        checkEntry(source, write = false)
        val destinationId = targetParent.child(name)
        val parent = resolver.resolve(targetParent)
        checkTarget(parent, write = true)
        require(parent.stat.kind == SafNodeKind.DIRECTORY) { "Target is not a directory" }
        val destination = resolver.entry(destinationId, allowMissing = true)
        requireParent(destination.file, parent.file)
        require(!resolver.isProtected(destinationId)) { "Protected document" }
        checkDestination(source, destination, parent.file)
        val created = ArrayList<Created>()
        try {
            copyEntry(id, destinationId, source.file, destination.file, created)
        } catch (error: Exception) {
            cleanupCopy(created)?.let(error::addSuppressed)
            throw error
        }
        return destinationId
    }

    private fun checkDestination(source: SafEntry, destination: SafEntry, parent: File, replace: Boolean = false) {
        if (destination.stat != null && (!replace || destination.stat.kind == SafNodeKind.DIRECTORY ||
            source.stat?.kind == SafNodeKind.DIRECTORY)) throw FileAlreadyExistsException(destination.id.toString())
        if (source.stat?.kind == SafNodeKind.DIRECTORY && parent.toPath().startsWith(source.file.toPath())) {
            throw IllegalArgumentException("Cannot place a directory inside itself")
        }
    }

    private fun copyEntry(sourceId: SafDocumentId, destinationId: SafDocumentId, sourceRoot: File, destinationFile: File,
        created: MutableList<Created>) {
        checkActive()
        val source = resolver.entry(sourceId)
        requireWithin(source.file, sourceRoot)
        val stat = source.stat ?: throw FileNotFoundException(sourceId.toString())
        val destination = resolver.entry(destinationId, allowMissing = true)
        if (destination.file != destinationFile) throw SecurityException("Target parent changed")
        if (destination.stat != null) throw FileAlreadyExistsException(destinationId.toString())
        if (stat.kind == SafNodeKind.DIRECTORY) {
            val path = guestPath(destinationFile)
            val mode = SafPermissionPolicy.mode(path, true, permissions.mode(path, true) ?: stat.permissionBits)
            posix.mkdir(destinationFile, SafPermissionPolicy.SSH_DIRECTORY)
            val identity = posix.lstat(destinationFile) ?: throw FileNotFoundException(destinationId.toString())
            created += Created(destinationFile, identity)
            for (name in posix.list(source.file)) {
                val child = sourceId.child(name)
                if (resolver.isHidden(child)) throw SecurityException("Protected child document")
                copyEntry(child, destinationId.child(name), sourceRoot, File(destinationFile, name), created)
            }
            checkActive()
            posix.chmod(destinationFile, mode)
        } else {
            val node = resolver.resolve(sourceId)
            // The top directory grants copying its ordinary descendants, not outside link targets.
            if (stat.kind == SafNodeKind.SYMLINK) checkTarget(node, write = false)
            else {
                requireWithin(node.file, sourceRoot)
                if (!node.stat.sameNode(stat)) throw SecurityException("Source document changed")
            }
            require(node.stat.kind == SafNodeKind.REGULAR) { "Only regular files and real directories can be copied" }
            val path = guestPath(destination.file)
            val mode = SafPermissionPolicy.mode(path, false, permissions.mode(path, false) ?: node.stat.permissionBits)
            val temp = temporary(destination.file.parentFile)
            try {
                posix.createFile(temp, SafPermissionPolicy.SSH_FILE)
                copyContent(node, temp)
                posix.chmod(temp, SafPermissionPolicy.mode(path, false, mode, prefix(temp, path)))
                val identity = posix.lstat(temp) ?: throw FileNotFoundException("Copy disappeared")
                checkActive()
                posix.rename(temp, destination.file)
                created += Created(destination.file, identity)
            } finally { removeTemporary(temp) }
        }
    }

    /** Applies only to a newly published ordinary node, never a symlink target. */
    fun applyMode(id: SafDocumentId) {
        val entry = resolver.entry(id)
        checkEntry(entry, write = true)
        applyTree(entry.file, entry.file)
    }

    private fun applyTree(file: File, boundary: File) {
        requireWithin(file, boundary)
        val stat = posix.lstat(file) ?: throw FileNotFoundException("Document disappeared")
        if (stat.kind != SafNodeKind.REGULAR && stat.kind != SafNodeKind.DIRECTORY) return
        val directory = stat.kind == SafNodeKind.DIRECTORY
        val path = guestPath(file)
        val mode = SafPermissionPolicy.mode(path, directory,
            permissions.mode(path, directory) ?: stat.permissionBits, if (!directory) prefix(file, path) else byteArrayOf())
        if (directory) {
            for (name in posix.list(file)) applyTree(File(file, name), boundary)
        }
        if (mode != stat.permissionBits) posix.chmod(file, mode)
    }

    private fun publishLink(id: SafDocumentId, entry: SafEntry, source: SafResolved?, preserve: Boolean,
        beforePublish: (File, SafStat, String) -> Unit): SafResolved {
        val published = replaceLink(entry, source, preserve, beforePublish)
        val result = resolver.resolve(id)
        checkTarget(result, write = true)
        val current = resolver.entry(id)
        checkEntry(current, write = true)
        if (result.file != entry.file || !result.stat.sameNode(published) || result.poolLink != null || result.poolObject) {
            throw SecurityException("Replaced document changed")
        }
        return result
    }

    private fun replaceLink(entry: SafEntry, source: SafResolved?, preserve: Boolean,
        beforePublish: (File, SafStat, String) -> Unit = { _, _, _ -> }): SafStat {
        val path = guestPath(entry.file)
        val mode = source?.stat?.permissionBits ?: permissions.mode(path, false)
        val temp = temporary(entry.file.parentFile)
        try {
            posix.createFile(temp, SafPermissionPolicy.SSH_FILE)
            if (preserve && source != null) {
                checkTarget(source, write = false)
                copyContent(source, temp)
            }
            posix.chmod(temp, SafPermissionPolicy.mode(path, false, mode, prefix(temp, path)))
            val published = posix.lstat(temp) ?: throw FileNotFoundException("Replacement disappeared")
            // Check the actual writable handle while the replacement is still private.
            beforePublish(temp, published, path)
            val current = posix.lstat(entry.file)
            if (current == null || entry.stat?.sameNode(current) != true) throw FileNotFoundException("Document changed")
            checkActive()
            posix.rename(temp, entry.file, replace = true)
            return published
        } finally { removeTemporary(temp) }
    }

    private fun remember(entry: SafEntry) {
        val stat = entry.stat ?: return
        val mode = when (stat.kind) {
            SafNodeKind.REGULAR, SafNodeKind.DIRECTORY -> stat.permissionBits
            SafNodeKind.SYMLINK -> try {
                val node = resolver.resolve(entry.id)
                // Remembering mode bits does not read the object's contents.
                try { checkTarget(node, write = false) }
                catch (_: SecurityException) { checkTarget(node, write = true) }
                node.takeIf { it.stat.kind == SafNodeKind.REGULAR }?.stat?.permissionBits
            } catch (_: FileNotFoundException) { null } catch (_: SecurityException) { null } catch (_: IllegalArgumentException) { null }
            else -> null
        }
        if (mode != null) permissions.remember(guestPath(entry.file), mode, stat.kind == SafNodeKind.DIRECTORY)
    }

    private fun dangling(id: SafDocumentId): Boolean = try {
        resolver.resolve(id)
        false
    } catch (_: FileNotFoundException) { true }

    private fun prefix(file: File, guestPath: String): ByteArray {
        if (!SafPermissionPolicy.needsContent(guestPath)) return byteArrayOf()
        return posix.input(file).use { input ->
        val bytes = ByteArray(4)
        var count = 0
        while (count < bytes.size) {
            val read = input.read(bytes, count, bytes.size - count)
            if (read < 0) break
            count += read
        }
        bytes.copyOf(count)
        }
    }

    private fun guestPath(file: File): String {
        val root = resolver.rootfs.toPath().toAbsolutePath().normalize()
        val path = file.toPath().toAbsolutePath().normalize()
        if (!path.startsWith(root)) throw SecurityException("Outside document root")
        return "/" + root.relativize(path).joinToString("/")
    }

    private fun checkEntry(entry: SafEntry, write: Boolean) = checkPath(entry.id.scope, guestPath(entry.file), write)

    private fun requireParent(file: File, parent: File) {
        if (file.parentFile != parent) throw SecurityException("Parent document changed")
    }

    private fun requireWithin(file: File, boundary: File) {
        if (!file.toPath().startsWith(boundary.toPath())) throw SecurityException("Document left the authorized directory")
    }

    private fun checkTarget(node: SafResolved, write: Boolean) = checkPath(node.id.scope, node.guestPath, write)

    private fun checkPath(scope: SafScope, path: String, write: Boolean) {
        val root = scope.guestRoot.trimEnd('/')
        if (path != root && !path.startsWith("$root/")) throw SecurityException("Outside document scope")
        authorize(SafDocumentId.of(scope, path.removePrefix(root).trimStart('/')), write)
    }

    private fun temporary(parent: File): File = File(parent, ".dsh-saf-${UUID.randomUUID()}.tmp")

    private fun copyContent(source: SafResolved, destination: File) {
        posix.input(source.file).use { input ->
            posix.output(destination).use { output ->
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                var remaining = source.stat.size
                while (remaining > 0) {
                    checkActive()
                    val count = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
                    if (count <= 0) throw IOException("Source changed while copying")
                    checkActive()
                    output.write(buffer, 0, count)
                    remaining -= count
                }
                checkActive()
            }
        }
    }

    private fun removeTemporary(file: File) {
        if (posix.lstat(file) != null) posix.unlink(file)
    }

    private fun cleanupCopy(created: List<Created>): Exception? {
        var failure: Exception? = null
        val blocked = ArrayList<Path>()
        fun record(error: Exception) {
            if (failure == null) failure = error else if (failure !== error) failure!!.addSuppressed(error)
        }
        fun current(entry: Created): SafStat? = posix.lstat(entry.file)?.also {
            if (!it.sameNode(entry.stat)) throw SecurityException("Copy destination changed")
        }
        for (entry in created.filter { it.stat.kind == SafNodeKind.DIRECTORY }) {
            if (blocked.any { entry.file.toPath().startsWith(it) }) continue
            try {
                val stat = current(entry)
                if (stat == null) blocked.add(entry.file.toPath())
                else {
                    val mode = stat.permissionBits or SafPermissionPolicy.SSH_DIRECTORY
                    if (mode != stat.permissionBits) posix.chmod(entry.file, mode)
                }
            } catch (error: Exception) {
                blocked.add(entry.file.toPath())
                record(error)
            }
        }
        for (entry in created.asReversed()) {
            if (blocked.any { entry.file.toPath().startsWith(it) }) continue
            try {
                val stat = current(entry) ?: continue
                if (stat.kind == SafNodeKind.DIRECTORY) posix.rmdir(entry.file) else posix.unlink(entry.file)
            } catch (error: Exception) { record(error) }
        }
        return failure
    }
}
