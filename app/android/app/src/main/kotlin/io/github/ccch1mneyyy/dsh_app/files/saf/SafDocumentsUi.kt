package io.github.ccch1mneyyy.dsh_app.files.saf

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.provider.DocumentsContract

object SafDocumentsUi {
    fun open(context: Context, activity: Activity?, scope: String): Boolean {
        val authority = SafSharePrefs.authority(context)
        fun launch(intent: Intent) {
            if (activity != null) activity.startActivity(intent)
            else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(
            DocumentsContract.buildRootUri(authority, scope), DocumentsContract.Root.MIME_TYPE_ITEM,
        )
        val system = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
        return SafDocumentsUiPolicy.open(
            query = {
                context.packageManager.queryIntentActivities(view, PackageManager.MATCH_DEFAULT_ONLY).map { candidate ->
                    val info = candidate.activityInfo
                    SafDocumentsUiPolicy.Candidate(info.packageName, info.name, info.exported,
                        info.applicationInfo.flags and system != 0)
                }
            },
            openRoot = { candidate ->
                launch(Intent(view).setComponent(ComponentName(candidate.packageName, candidate.className)))
            },
        )
    }
}
