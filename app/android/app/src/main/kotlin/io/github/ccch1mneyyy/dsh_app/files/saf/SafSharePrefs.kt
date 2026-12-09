package io.github.ccch1mneyyy.dsh_app.files.saf

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** Android persistence and URI grants; policy and callback serialization live in [state]. */
class SafSharePrefs private constructor(private val app: Context) {
    private val prefs = app.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
    val state = SafShareState(
        prefs.getBoolean("safWorkspaceShare", false),
        prefs.getBoolean("safRootMaintenance", false),
    )
    private val trackedIds = mapOf(
        "workspace" to ConcurrentHashMap.newKeySet<String>(),
        "rootfs" to ConcurrentHashMap.newKeySet<String>(),
    )
    private val trackedOverflow = ConcurrentHashMap<String, Boolean>()

    fun rememberDocumentId(documentId: String) {
        val scope = when {
            documentId.startsWith("workspace:/") -> "workspace"
            documentId.startsWith("rootfs:/") -> "rootfs"
            else -> return
        }
        if (documentId == "$scope:/") return
        val ids = trackedIds[scope] ?: return
        if (trackedOverflow[scope] == true) return
        if (ids.size >= MAX_TRACKED_IDS) {
            trackedOverflow[scope] = true
            ids.clear()
        } else {
            ids += documentId
        }
    }

    private fun drainTrackedIds(scope: String): Pair<Set<String>, Boolean> {
        val overflow = trackedOverflow.remove(scope) == true
        val ids = trackedIds[scope] ?: return emptySet<String>() to overflow
        val drained = LinkedHashSet<String>()
        val iterator = ids.iterator()
        while (iterator.hasNext()) {
            val id = iterator.next()
            drained += id
            iterator.remove()
        }
        return drained to overflow
    }

    private fun clearTrackedIds() {
        trackedIds.values.forEach { it.clear() }
        trackedOverflow.clear()
    }

    fun setWorkspace(enabled: Boolean) = state.setWorkspace(
        enabled,
        persist = { prefs.edit().putBoolean("safWorkspaceShare", it).commit() },
        prepare = { ensureWorkspace(app) },
        revoke = {
            val (ids, overflow) = drainTrackedIds("workspace")
            revokeScopePermissions(app, "workspace", ids, forceAll = overflow || !state.rootMaintenanceEnabled)
        },
        changed = { notifyRootsChanged(app) },
    )

    fun setRootMaintenance(enabled: Boolean, checkStopped: () -> Unit, onEnabled: () -> Unit) = state.setRootMaintenance(
        enabled,
        checkStopped = checkStopped,
        persist = { prefs.edit().putBoolean("safRootMaintenance", it).commit() },
        revoke = {
            val (ids, overflow) = drainTrackedIds("rootfs")
            revokeScopePermissions(app, "rootfs", ids, forceAll = overflow || !state.workspaceEnabled)
        },
        changed = {}, // RuntimeController publishes after releasing its admission barrier.
        onEnabled = onEnabled,
    )

    fun <T> withRootMutation(action: () -> T): T = state.withRootMutation(
        revoke = {
            clearTrackedIds()
            revokeAllDocumentPermissions(app)
        },
        changed = { notifyRootsChanged(app) },
        action = action,
    )

    companion object {
        @Volatile private var instance: SafSharePrefs? = null

        fun get(context: Context): SafSharePrefs = instance ?: synchronized(this) {
            instance ?: SafSharePrefs(context.applicationContext).also { instance = it }
        }

        fun authority(context: Context): String = "${context.packageName}.documents"

        fun notifyRootsChanged(context: Context) {
            context.contentResolver.notifyChange(DocumentsContract.buildRootsUri(authority(context)), null)
        }

        /** An entire runtime namespace is retiring; both scopes and all their old URI forms retire together. */
        fun revokeAllDocumentPermissions(context: Context) {
            val root = Uri.Builder().scheme("content").authority(authority(context)).build()
            context.revokeUriPermission(root, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }

        private const val MAX_TRACKED_IDS = 4096

        fun revokeScopePermissions(
            context: Context,
            scope: String,
            trackedDocumentIds: Set<String> = emptySet(),
            forceAll: Boolean = false,
        ) {
            require(scope == "workspace" || scope == "rootfs")
            if (forceAll) {
                revokeAllDocumentPermissions(context)
                return
            }
            val authority = authority(context)
            val rootId = "$scope:/"
            val uris = linkedSetOf(
                DocumentsContract.buildTreeDocumentUri(authority, rootId),
                DocumentsContract.buildDocumentUri(authority, rootId),
            )
            for (id in trackedDocumentIds) {
                if (id.startsWith(rootId)) {
                    uris += DocumentsContract.buildDocumentUri(authority, id)
                    uris += DocumentsContract.buildTreeDocumentUri(authority, id)
                }
            }
            // A document ID is one encoded URI segment: revoking the root document
            // alone does not match a separately persisted child document or child tree.
            var failure: Exception? = null
            try {
                for (grant in context.contentResolver.outgoingPersistedUriPermissions) {
                    val uri = grant.uri
                    if (uri.authority != authority) continue
                    val tree = if (DocumentsContract.isTreeUri(uri))
                        runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrNull() else null
                    val document = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
                    if (tree?.startsWith(rootId) == true || document?.startsWith(rootId) == true) uris += uri
                }
            } catch (error: Exception) { failure = error }
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            for (uri in uris) {
                try { context.revokeUriPermission(uri, flags) }
                catch (error: Exception) { if (failure == null) failure = error }
            }
            failure?.let { throw it }
        }

        /** Pin each directory before mkdir: the live guest may replace /root concurrently. */
        fun ensureWorkspace(context: Context) {
            val rootfs = File(context.filesDir, "runtime/rootfs")
            try { Os.lstat(rootfs.path) }
            catch (error: ErrnoException) {
                if (error.errno == OsConstants.ENOENT) return
                throw error
            }
            openDirectory(rootfs.path).use { root ->
                ensureDirectory(root, "root").use { home ->
                    ensureDirectory(home, "workspace").close()
                }
            }
        }

        private fun openDirectory(path: String): ParcelFileDescriptor {
            val fd = Os.open(path, OsConstants.O_RDONLY or SafLinuxFlags.directory(OsConstants.O_NOFOLLOW) or
                OsConstants.O_NOFOLLOW or SafLinuxFlags.O_CLOEXEC, 0)
            return try { ParcelFileDescriptor.dup(fd) } finally { Os.close(fd) }
        }

        private fun ensureDirectory(parent: ParcelFileDescriptor, name: String): ParcelFileDescriptor {
            val path = "/proc/self/fd/${parent.fd}/$name"
            var created = false
            try {
                Os.mkdir(path, 0x1ed)
                created = true
            } catch (error: ErrnoException) {
                if (error.errno != OsConstants.EEXIST) throw error
            }
            val directory = openDirectory(path)
            try {
                if (created) Os.fchmod(directory.fileDescriptor, 0x1ed)
                return directory
            } catch (error: Exception) {
                directory.close()
                throw error
            }
        }
    }
}
