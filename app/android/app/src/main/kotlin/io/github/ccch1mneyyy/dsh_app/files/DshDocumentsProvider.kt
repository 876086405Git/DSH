package io.github.ccch1mneyyy.dsh_app.files

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.HandlerThread
import android.os.OperationCanceledException
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.ProxyFileDescriptorCallback
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import android.webkit.MimeTypeMap
import io.github.ccch1mneyyy.dsh_app.files.saf.OsSafPosix
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocumentAccess
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocumentId
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocumentInfo
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocumentRevocations
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocuments
import io.github.ccch1mneyyy.dsh_app.files.saf.SafDocumentStream
import io.github.ccch1mneyyy.dsh_app.files.saf.SafOpenMode
import io.github.ccch1mneyyy.dsh_app.files.saf.SafPathResolver
import io.github.ccch1mneyyy.dsh_app.files.saf.SafScope
import io.github.ccch1mneyyy.dsh_app.files.saf.SafSharePrefs
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import java.io.FileNotFoundException
import java.io.IOException

/** Android cursors, caller grants and proxy descriptors around the shared document core. */
class DshDocumentsProvider : DocumentsProvider() {
    private lateinit var app: Context
    private lateinit var authority: String
    private lateinit var documents: SafDocuments
    private lateinit var posix: OsSafPosix
    private val revocations = SafDocumentRevocations { revokeKnownPermissions(it) }
    private val proxyHandler by lazy {
        Handler(HandlerThread("dsh-documents").apply { start() }.looper)
    }

    override fun onCreate(): Boolean {
        app = requireNotNull(context).applicationContext
        authority = SafSharePrefs.authority(app)
        val rootfs = GuestFiles.rootfs(app)
        posix = OsSafPosix(rootfs)
        documents = SafDocuments(
            SafPathResolver(rootfs, posix),
            SafSharePrefs.get(app).state,
            { RuntimeController.get(app).isRootfsSafeForMaintenance() },
            invalidated = revocations::invalidate,
            mimeTypeFromExtension = MimeTypeMap.getSingleton()::getMimeTypeFromExtension,
        )
        return true
    }

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? = SafSharePrefs.get(app).state.withDocumentCall {
        revocations.call { super.call(method, arg, extras) }
    }

    override fun canonicalize(uri: Uri): Uri? = documentCall {
        val state = SafSharePrefs.get(app).state
        state.withDocumentCall {
            val segments = uri.pathSegments
            if (uri.authority == authority && segments.size == 4 && segments[0] == "tree" && segments[2] == "document") {
                val id = SafDocumentId.parse(segments[3])
                state.withAccess(id.scope.id, { RuntimeController.get(app).isRootfsSafeForMaintenance() }) {
                    super.canonicalize(uri)
                }
            } else super.canonicalize(uri)
        }
    }

    override fun queryRoots(projection: Array<out String>?): Cursor = documentCall {
        val cursor = MatrixCursor(projection ?: ROOT_COLUMNS)
        val label = app.applicationInfo.loadLabel(app.packageManager).toString()
        for (scope in documents.roots()) {
            val title = "$label ${if (scope == SafScope.WORKSPACE) "Workspace" else "Ubuntu (maintenance)"}"
            cursor.addRow(cursor.columnNames.map { column ->
                when (column) {
                    Root.COLUMN_ROOT_ID -> scope.id
                    Root.COLUMN_DOCUMENT_ID -> "${scope.id}:/"
                    Root.COLUMN_TITLE -> title
                    Root.COLUMN_SUMMARY -> scope.id
                    Root.COLUMN_ICON -> app.applicationInfo.icon
                    Root.COLUMN_FLAGS -> Root.FLAG_SUPPORTS_CREATE or Root.FLAG_LOCAL_ONLY or Root.FLAG_SUPPORTS_IS_CHILD
                    Root.COLUMN_MIME_TYPES -> "*/*"
                    else -> null
                }
            })
        }
        cursor.apply { setNotificationUri(app.contentResolver, DocumentsContract.buildRootsUri(authority)) }
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor = documentCall {
        val info = documents.query(documentId, callerAccess())
        SafSharePrefs.get(app).rememberDocumentId(info.id.toString())
        MatrixCursor(projection ?: DOCUMENT_COLUMNS).apply {
            addDocument(info)
            setNotificationUri(app.contentResolver, documentUri(documentId))
        }
    }

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?): Cursor = documentCall {
        val children = documents.children(parentDocumentId, callerAccess())
        val prefs = SafSharePrefs.get(app)
        prefs.rememberDocumentId(parentDocumentId)
        MatrixCursor(projection ?: DOCUMENT_COLUMNS).apply {
            for (child in children) {
                prefs.rememberDocumentId(child.id.toString())
                addDocument(child)
            }
            setNotificationUri(app.contentResolver, DocumentsContract.buildChildDocumentsUri(authority, parentDocumentId))
        }
    }

    override fun getDocumentType(documentId: String): String = documentCall {
        documents.query(documentId, callerAccess()).mimeType
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean = documentCall {
        documents.isChild(parentDocumentId, documentId)
    }

    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String = documentCall {
        documents.create(parentDocumentId, mimeType, displayName, callerAccess()).also {
            SafSharePrefs.get(app).rememberDocumentId(it)
            notifyDocuments(it, parentDocumentId)
        }
    }

    override fun deleteDocument(documentId: String) = documentCall {
        documents.delete(documentId, callerAccess())
        notifyDocuments(documentId)
    }

    override fun renameDocument(documentId: String, displayName: String): String? = documentCall {
        val renamed = documents.rename(documentId, displayName, callerAccess())
        SafSharePrefs.get(app).rememberDocumentId(renamed)
        notifyDocuments(documentId, renamed)
        // The framework transfers the old exact grant before revoking the old ID.
        renamed.takeIf { it != documentId }
    }

    override fun moveDocument(sourceDocumentId: String, sourceParentDocumentId: String, targetParentDocumentId: String): String = documentCall {
        documents.move(sourceDocumentId, sourceParentDocumentId, targetParentDocumentId, callerAccess()).also { moved ->
            SafSharePrefs.get(app).rememberDocumentId(moved)
            notifyDocuments(sourceDocumentId, moved, sourceParentDocumentId, targetParentDocumentId)
        }
    }

    override fun copyDocument(sourceDocumentId: String, targetParentDocumentId: String): String = documentCall {
        documents.copy(sourceDocumentId, targetParentDocumentId, callerAccess()).also { copied ->
            SafSharePrefs.get(app).rememberDocumentId(copied)
            notifyDocuments(copied, targetParentDocumentId)
        }
    }

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor = documentCall {
        signal?.throwIfCanceled()
        val access = callerAccess()
        val parsedMode = SafOpenMode.parse(mode)
        val storage = app.getSystemService(StorageManager::class.java) ?: throw FileNotFoundException("Document storage unavailable")
        val stream = documents.open(documentId, mode, access) { file, flags, expected -> posix.openRegular(file, flags, expected) }
        SafSharePrefs.get(app).rememberDocumentId(documentId)
        var descriptor: ParcelFileDescriptor? = null
        try {
            signal?.throwIfCanceled()
            val proxyMode = when (parsedMode) {
                SafOpenMode.READ -> ParcelFileDescriptor.MODE_READ_ONLY
                SafOpenMode.READ_WRITE, SafOpenMode.READ_WRITE_TRUNCATE -> ParcelFileDescriptor.MODE_READ_WRITE
                else -> ParcelFileDescriptor.MODE_WRITE_ONLY
            }
            descriptor = storage.openProxyFileDescriptor(proxyMode, object : ProxyFileDescriptorCallback() {
                override fun onGetSize(): Long = proxyCall("size") { stream.size() }
                override fun onRead(offset: Long, size: Int, data: ByteArray): Int = proxyCall("read") { stream.read(offset, size, data) }
                override fun onWrite(offset: Long, size: Int, data: ByteArray): Int = proxyCall("write") { stream.write(offset, size, data) }
                override fun onFsync() = proxyCall("fsync") { stream.flush() }
                override fun onRelease() {
                    try { closeStream(stream) }
                    finally { if (parsedMode.writable) notifyDocuments(documentId) }
                }
            }, proxyHandler)
            signal?.throwIfCanceled()
            descriptor
        } catch (error: Exception) {
            runCatching { descriptor?.close() }
            closeStream(stream)
            if (parsedMode.writable) notifyDocuments(documentId)
            throw error
        }
    }

    private fun callerAccess(): SafDocumentAccess {
        val uid = Binder.getCallingUid()
        val pid = Binder.getCallingPid()
        val privileged = uid == Process.myUid() ||
            app.checkPermission(Manifest.permission.MANAGE_DOCUMENTS, pid, uid) == PackageManager.PERMISSION_GRANTED
        fun granted(uri: Uri, flags: Int) = app.checkUriPermission(uri, pid, uid, flags) == PackageManager.PERMISSION_GRANTED
        return SafDocumentAccess(
            direct = { id, flags -> granted(documentUri(id.toString()), flags) },
            tree = { parent, id, flags ->
                val tree = DocumentsContract.buildTreeDocumentUri(authority, parent.toString())
                granted(DocumentsContract.buildDocumentUriUsingTree(tree, id.toString()), flags)
            },
            privileged = privileged,
        )
    }

    private fun MatrixCursor.addDocument(info: SafDocumentInfo) {
        var flags = 0
        if (info.writable) flags = flags or Document.FLAG_SUPPORTS_WRITE
        if (info.canCreate) flags = flags or Document.FLAG_DIR_SUPPORTS_CREATE
        if (info.canDelete) flags = flags or Document.FLAG_SUPPORTS_DELETE
        if (info.canRename) flags = flags or Document.FLAG_SUPPORTS_RENAME
        if (info.canMove) flags = flags or Document.FLAG_SUPPORTS_MOVE
        if (info.canCopy) flags = flags or Document.FLAG_SUPPORTS_COPY
        addRow(columnNames.map { column ->
            when (column) {
                Document.COLUMN_DOCUMENT_ID -> info.id
                Document.COLUMN_DISPLAY_NAME -> info.name
                Document.COLUMN_MIME_TYPE -> info.mimeType
                Document.COLUMN_FLAGS -> flags
                Document.COLUMN_SIZE -> if (info.directory) null else info.size
                Document.COLUMN_LAST_MODIFIED -> info.modifiedAtMs
                Document.COLUMN_ICON -> app.applicationInfo.icon
                else -> null
            }
        })
    }

    private fun documentUri(id: String): Uri = DocumentsContract.buildDocumentUri(authority, id)

    private fun revokeKnownPermissions(raw: String) {
        val id = SafDocumentId.parse(raw)
        val uris = linkedSetOf(documentUri(raw), DocumentsContract.buildTreeDocumentUri(authority, raw))
        for (ancestor in SafDocumentRevocations.ancestors(id)) {
            val tree = DocumentsContract.buildTreeDocumentUri(authority, ancestor.toString())
            uris += DocumentsContract.buildDocumentUriUsingTree(tree, raw)
        }
        var failure: Exception? = null
        try {
            for (grant in app.contentResolver.outgoingPersistedUriPermissions) {
                if (grant.uri.authority == authority && SafDocumentRevocations.isRetiredGrant(id, grant.uri.pathSegments)) {
                    uris += grant.uri
                }
            }
        } catch (error: Exception) { failure = error }
        for (uri in uris) {
            try { app.revokeUriPermission(uri, SafDocumentAccess.READ or SafDocumentAccess.WRITE) }
            catch (error: Exception) {
                if (failure == null) failure = error else failure.addSuppressed(error)
            }
        }
        failure?.let { throw it }
    }

    private fun notifyDocuments(vararg documentIds: String) {
        val uris = linkedSetOf<Uri>()
        for (raw in documentIds) {
            uris += documentUri(raw)
            SafDocumentId.parse(raw).parent()?.let { uris += DocumentsContract.buildChildDocumentsUri(authority, it.toString()) }
        }
        for (uri in uris) {
            try { app.contentResolver.notifyChange(uri, null) }
            catch (error: Exception) { Log.w(TAG, "Document notification failed", error) }
        }
    }

    private fun closeStream(stream: SafDocumentStream) {
        try { stream.close() }
        catch (error: Exception) { Log.w(TAG, "Document close failed", error) }
    }

    private inline fun <T> documentCall(block: () -> T): T = try {
        // A cold persisted maintenance gate waits for the controller's worker verification.
        if (SafSharePrefs.get(app).state.rootMaintenanceEnabled) RuntimeController.get(app)
        block()
    }
    catch (error: FileNotFoundException) { throw error }
    catch (error: IOException) { throw FileNotFoundException("Document operation failed").apply { initCause(error) } }

    private inline fun <T> proxyCall(operation: String, block: () -> T): T = try { block() }
    catch (error: Exception) {
        if (error is ErrnoException) throw error
        val errno = (error.cause as? ErrnoException)?.errno ?: when (error) {
            is SecurityException -> OsConstants.EACCES
            is FileNotFoundException -> OsConstants.ENOENT
            is OperationCanceledException -> OsConstants.EINTR
            is IllegalArgumentException -> OsConstants.EINVAL
            is IllegalStateException -> OsConstants.EBADF
            else -> OsConstants.EIO
        }
        throw ErrnoException(operation, errno).apply { initCause(error) }
    }

    companion object {
        private const val TAG = "DshDocumentsProvider"
        private val ROOT_COLUMNS = arrayOf(Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY, Root.COLUMN_FLAGS, Root.COLUMN_ICON, Root.COLUMN_MIME_TYPES)
        private val DOCUMENT_COLUMNS = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE, Document.COLUMN_FLAGS, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED)
    }
}
