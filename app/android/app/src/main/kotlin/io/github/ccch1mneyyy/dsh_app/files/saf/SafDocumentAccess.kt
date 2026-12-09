package io.github.ccch1mneyyy.dsh_app.files.saf

/** Checks complete target URIs, including temporary and exact document grants. */
class SafDocumentAccess(
    private val direct: (SafDocumentId, Int) -> Boolean,
    private val tree: (SafDocumentId, SafDocumentId, Int) -> Boolean,
    private val privileged: Boolean = false,
) {
    fun require(id: SafDocumentId, flags: Int) {
        require(flags in 1..3) { "Invalid access flags" }
        if (privileged || direct(id, flags)) return
        var ancestor: SafDocumentId? = id
        while (ancestor != null) {
            if (tree(ancestor, id, flags)) return
            ancestor = ancestor.parent()
        }
        throw SecurityException("No permission for the resolved document")
    }

    companion object {
        const val READ = 1
        const val WRITE = 2

        fun target(scope: SafScope, guestPath: String): SafDocumentId {
            val root = scope.guestRoot.trimEnd('/')
            if (guestPath != root && !guestPath.startsWith("$root/")) {
                throw SecurityException("Target leaves document scope")
            }
            return SafDocumentId.of(scope, guestPath.removePrefix(root).trimStart('/'))
        }
    }
}
