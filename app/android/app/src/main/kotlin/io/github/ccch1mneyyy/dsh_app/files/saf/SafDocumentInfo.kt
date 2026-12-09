package io.github.ccch1mneyyy.dsh_app.files.saf

data class SafDocumentInfo(
    val id: String,
    val name: String,
    val mimeType: String,
    val directory: Boolean,
    val size: Long,
    val modifiedAtMs: Long,
    val readable: Boolean,
    val writable: Boolean,
    val canDelete: Boolean,
    val canRename: Boolean,
    val canMove: Boolean,
    val canCopy: Boolean,
    val canCreate: Boolean,
)
