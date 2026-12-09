package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FileNotFoundException

data class SafEntry(val id: SafDocumentId, val file: File, val stat: SafStat?)
enum class SafPoolKind { PROOT, TAWCROOT }
data class SafPoolLink(val file: File, val kind: SafPoolKind)
data class SafResolved(
    val id: SafDocumentId,
    val file: File,
    val stat: SafStat,
    val poolLink: SafPoolLink?,
    val guestPath: String,
    val poolObject: Boolean = false,
)

/** Interprets links in the guest namespace. Callers must pin directories before host I/O. */
class SafPathResolver(
    rootfs: File,
    val posix: SafPosix = NioSafPosix(),
    private val maxLinks: Int = 40,
) {
    val rootfs: File = rootfs.absoluteFile.toPath().normalize().toFile()
    private val workspace = File(this.rootfs, "root/workspace")
    private val l2s = File(this.rootfs, "root/.l2s")
    private val tawc = File(this.rootfs.parentFile, "tawcroot")

    init { require(maxLinks > 0) }

    fun scopeRoot(scope: SafScope): File = if (scope == SafScope.ROOTFS) rootfs else workspace

    fun entry(id: SafDocumentId, allowMissing: Boolean = false): SafEntry {
        val result = walk(id, followFinal = false, allowMissing = allowMissing)
        return SafEntry(id, result.file, result.stat)
    }

    fun resolve(id: SafDocumentId): SafResolved {
        val result = walk(id, followFinal = true, allowMissing = false)
        return SafResolved(id, result.file, result.stat!!, result.poolLink, result.guestPath, result.poolObject)
    }

    fun isHidden(id: SafDocumentId): Boolean = blocked(guestSegments(id.guestPath))

    fun isProtected(id: SafDocumentId): Boolean {
        if (id.isRoot || isHidden(id)) return true
        val file = entry(id, allowMissing = true).file
        return file == rootfs || file == File(rootfs, "root") || file == workspace
    }

    fun requireMutableEntry(id: SafDocumentId): SafEntry {
        if (id.isRoot || isHidden(id)) throw SecurityException("Cannot change a shared root")
        val entry = entry(id, allowMissing = true)
        if (entry.file == rootfs || entry.file == File(rootfs, "root") || entry.file == workspace) {
            throw SecurityException("Cannot change a shared root")
        }
        return entry
    }

    fun isChildDocument(parent: SafDocumentId, child: SafDocumentId): Boolean {
        if (!child.isDescendantOf(parent)) return false
        return try {
            val parentFile = resolve(parent)
            if (parentFile.stat.kind != SafNodeKind.DIRECTORY) return false
            val childEntry = entry(child)
            val childPath = childEntry.file.toPath()
            val root = parentFile.file.toPath()
            if (childPath == root || !childPath.startsWith(root)) return false
            val target = try { resolve(child) } catch (_: FileNotFoundException) {
                // A dangling leaf can be deleted without granting access to a missing target.
                return childEntry.stat?.kind == SafNodeKind.SYMLINK
            }
            // The first pool name is the COW anchor; later guest hops can name another object.
            val targetPath = if (target.poolObject) host(guestSegments(target.guestPath)).toPath() else target.file.toPath()
            targetPath != root && targetPath.startsWith(root)
        } catch (_: SecurityException) { false } catch (_: FileNotFoundException) { false }
    }

    private data class Walk(
        val file: File,
        val stat: SafStat?,
        val poolLink: SafPoolLink?,
        val guestPath: String,
        val poolObject: Boolean = false,
    )

    private fun walk(id: SafDocumentId, followFinal: Boolean, allowMissing: Boolean): Walk {
        if (isHidden(id)) throw SecurityException("Hidden guest directory")
        requireDirectory(rootfs)
        val floor = guestSegments(id.scope.guestRoot)
        if (id.scope == SafScope.WORKSPACE) {
            requireDirectory(File(rootfs, "root"))
            requireDirectory(workspace)
        }
        val resolved = ArrayList(floor)
        val pending = ArrayDeque(id.segments)
        var poolLink: SafPoolLink? = null
        var links = 0
        fun countLink() {
            if (++links > maxLinks) throw SecurityException("Too many symbolic links")
        }

        while (pending.isNotEmpty()) {
            val segment = pending.removeFirst()
            when (segment) {
                "", "." -> continue
                ".." -> {
                    if (resolved.size <= floor.size) throw SecurityException("Link leaves document scope")
                    resolved.removeAt(resolved.lastIndex)
                    continue
                }
            }
            val parts = resolved + segment
            if (blocked(parts)) throw SecurityException("Hidden guest directory")
            val file = host(parts)
            val stat = posix.lstat(file)
            if (stat == null) {
                if (pending.isEmpty() && allowMissing) return Walk(file, null, poolLink, guest(parts))
                throw FileNotFoundException("Document does not exist")
            }
            if (stat.kind != SafNodeKind.SYMLINK || (!followFinal && pending.isEmpty())) {
                resolved += segment
                if (pending.isEmpty()) return Walk(file, stat, poolLink, guest(parts))
                if (stat.kind != SafNodeKind.DIRECTORY) throw FileNotFoundException("Not a directory")
                continue
            }

            countLink()
            var target = posix.readlink(file)
            while (true) {
                val pool = poolTarget(target, resolved) ?: break
                if (pending.isEmpty() && poolLink == null) poolLink = SafPoolLink(file, pool.kind)
                val objectFile = poolFile(pool)
                val objectStat = posix.lstat(objectFile) ?: throw FileNotFoundException("Missing link object")
                when (objectStat.kind) {
                    SafNodeKind.REGULAR -> {
                        if (pending.isNotEmpty()) throw FileNotFoundException("Not a directory")
                        return Walk(objectFile, objectStat, poolLink, guest(parts), poolObject = true)
                    }
                    SafNodeKind.SYMLINK -> {
                        countLink()
                        target = posix.readlink(objectFile)
                        // PRoot's intermediate names can be relative within its reserved pool.
                        if (pool.kind == SafPoolKind.PROOT && target.startsWith(".l2s.") && '/' !in target) {
                            target = "/root/.l2s/$target"
                        }
                    }
                    else -> throw FileNotFoundException("Link object is not a regular file")
                }
            }

            target = guestTarget(target)
            if (target.isEmpty() || '\u0000' in target || '\\' in target) {
                throw SecurityException("Invalid symbolic link target")
            }
            var next = guestSegments(target)
            if (target.startsWith('/')) {
                var prefix = 0
                for (part in floor) {
                    while (next.getOrNull(prefix) == ".") prefix++
                    if (next.getOrNull(prefix++) != part) throw SecurityException("Link leaves document scope")
                }
                next = next.drop(prefix)
                resolved.clear()
                resolved += floor
            }
            // A trailing slash requires a directory even when it names a regular-file leaf.
            if (target.endsWith('/')) next = next + "."
            next.asReversed().forEach { pending.addFirst(it) }
        }
        val file = host(resolved)
        return Walk(file, posix.lstat(file) ?: throw FileNotFoundException("Document does not exist"), poolLink, guest(resolved))
    }

    private data class Pool(val kind: SafPoolKind, val name: String)

    private fun poolTarget(raw: String, parent: List<String>): Pool? {
        if (raw.isEmpty() || '\u0000' in raw || '\\' in raw) throw SecurityException("Invalid symbolic link target")
        if (raw.startsWith("tawcroot:")) {
            val token = raw.removePrefix("tawcroot:link:")
            if (!raw.startsWith("tawcroot:link:") || !TOKEN.matches(token)) throw SecurityException("Invalid link token")
            return Pool(SafPoolKind.TAWCROOT, token)
        }
        val target = guestTarget(raw)
        val parts = if (target.startsWith('/')) ArrayList<String>() else ArrayList(parent)
        val segments = guestSegments(target)
        var named = false
        for (segment in segments) {
            when (segment) {
                "." -> { if (named) return null else continue }
                ".." -> {
                    // Normal links need the full walk: a/.. must resolve a before backing up.
                    if (named) return null
                    if (parts.isEmpty() || isPoolPath(parts)) throw SecurityException("Link leaves guest root")
                    parts.removeAt(parts.lastIndex)
                }
                else -> { parts += segment; named = true }
            }
            if (parts.firstOrNull() in HIDDEN_ROOTS) throw SecurityException("Hidden guest directory")
        }
        if (!isPoolPath(parts)) return null
        if (parts.size != 3 || !parts[2].startsWith(".l2s.") || parts[2].length == 5 || target.endsWith('/')) {
            throw SecurityException("Cannot browse the link pool")
        }
        return Pool(SafPoolKind.PROOT, parts[2])
    }

    private fun poolFile(pool: Pool): File = when (pool.kind) {
        SafPoolKind.PROOT -> {
            requireDirectory(File(rootfs, "root"))
            requireDirectory(l2s)
            File(l2s, pool.name)
        }
        SafPoolKind.TAWCROOT -> {
            requireDirectory(tawc)
            val links = File(tawc, "link")
            requireDirectory(links)
            File(links, pool.name)
        }
    }

    private fun guestTarget(target: String): String {
        val path = rootfs.path
        if (target == path) return "/"
        if (target.startsWith("$path/")) return target.removePrefix(path)
        val runtime = rootfs.parentFile.path
        if (target == runtime || target.startsWith("$runtime/")) throw SecurityException("Host path is outside the guest root")
        return target
    }

    private fun requireDirectory(file: File) {
        val stat = posix.lstat(file) ?: throw FileNotFoundException("Directory does not exist")
        if (stat.kind != SafNodeKind.DIRECTORY) throw SecurityException("Directory anchor is not a real directory")
    }

    private fun host(parts: List<String>): File = if (parts.isEmpty()) rootfs else File(rootfs, parts.joinToString("/"))
    private fun guest(parts: List<String>): String = "/" + parts.joinToString("/")
    private fun guestSegments(path: String): List<String> = path.split('/').filter { it.isNotEmpty() }
    private fun isPoolPath(parts: List<String>): Boolean = parts.size >= 2 && parts[0] == "root" && parts[1] == ".l2s"
    private fun blocked(parts: List<String>): Boolean = parts.firstOrNull() in HIDDEN_ROOTS || isPoolPath(parts)

    companion object {
        private val HIDDEN_ROOTS = setOf("proc", "sys", "dev", "sdcard", "storage")
        private val TOKEN = Regex("[0-9]+(-[0-9]+)?")
    }
}
