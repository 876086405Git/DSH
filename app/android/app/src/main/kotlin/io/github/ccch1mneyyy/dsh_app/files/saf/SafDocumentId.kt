package io.github.ccch1mneyyy.dsh_app.files.saf

enum class SafScope(val id: String, val guestRoot: String) {
    WORKSPACE("workspace", "/root/workspace"),
    ROOTFS("rootfs", "/"),
}

class SafDocumentId private constructor(val scope: SafScope, val relativePath: String) {
    val isRoot: Boolean get() = relativePath.isEmpty()
    val segments: List<String> get() = if (isRoot) emptyList() else relativePath.split('/')
    val guestPath: String get() = if (isRoot) scope.guestRoot else scope.guestRoot.trimEnd('/') + "/$relativePath"

    fun child(name: String): SafDocumentId {
        checkSegment(name)
        return SafDocumentId(scope, if (isRoot) name else "$relativePath/$name")
    }

    fun parent(): SafDocumentId? = if (isRoot) null else SafDocumentId(scope, relativePath.substringBeforeLast('/', ""))

    fun isDescendantOf(parent: SafDocumentId): Boolean = scope == parent.scope && this != parent &&
        (parent.isRoot || relativePath.startsWith(parent.relativePath + "/"))

    override fun toString(): String = "${scope.id}:/$relativePath"
    override fun equals(other: Any?): Boolean = other is SafDocumentId && scope == other.scope && relativePath == other.relativePath
    override fun hashCode(): Int = 31 * scope.hashCode() + relativePath.hashCode()

    companion object {
        fun parse(value: String): SafDocumentId {
            val scope = SafScope.values().firstOrNull { value.startsWith("${it.id}:/") }
                ?: throw IllegalArgumentException("Invalid document scope")
            return of(scope, value.substring(scope.id.length + 2))
        }

        fun of(scope: SafScope, relativePath: String = ""): SafDocumentId {
            if (relativePath.isNotEmpty()) relativePath.split('/').forEach(::checkSegment)
            return SafDocumentId(scope, relativePath)
        }

        private fun checkSegment(segment: String) {
            // Reserve encoded dot segments without decoding other names.
            val dots = segment.replace("%2e", ".", ignoreCase = true)
            require(segment.isNotEmpty() && dots != "." && dots != ".." &&
                segment.none { it == '/' || it == '\\' || it == '\u0000' || it == ':' }) { "Invalid document path" }
        }
    }
}
