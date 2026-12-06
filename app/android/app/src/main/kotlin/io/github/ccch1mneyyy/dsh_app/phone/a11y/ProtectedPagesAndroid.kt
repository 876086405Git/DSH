package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.app.LocaleManager
import android.content.Context
import android.icu.util.ULocale
import android.os.Build

/** Match titles only when Settings is expected to use a language covered by the title list. */
internal fun isProtectedPage(context: Context, packageName: String?, titles: List<String>): Boolean {
    if (ProtectedPages.isProtected(packageName, titles)) return true
    if (packageName !in ProtectedPages.settingsPackages) return false
    val locales = if (Build.VERSION.SDK_INT >= 33) {
        context.getSystemService(LocaleManager::class.java)?.systemLocales
    } else {
        context.resources.configuration.locales
    }
    return !ProtectedPages.supportsSettingsTitles(locales?.get(0)) {
        ULocale.addLikelySubtags(ULocale.forLocale(it)).script
    }
}
