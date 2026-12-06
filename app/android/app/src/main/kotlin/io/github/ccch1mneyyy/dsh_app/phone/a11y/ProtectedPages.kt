package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.util.Locale

// System pages always handed back to the person: accessibility, device admin, developer options, app
// install / uninstall, permission pages — so the agent can never grant itself
// anything. The driver reads these pages but refuses to act on them. Plain Kotlin.

object ProtectedPages {
    internal const val SYSTEM_UI = "com.android.systemui"

    private const val NOTIFICATION_ROW = "com.android.systemui:id/expandableNotificationRow"

    /** A marker or native package protects only its notification, never the whole shade. */
    internal fun ownNotificationBounds(windows: List<UiWindow>, ownPackage: String): List<Box> =
        ownNotificationBounds(windows, ownPackage, null)

    private fun ownNotificationBounds(windows: List<UiWindow>, ownPackage: String, movingList: UiNode?): List<Box> {
        val bounds = linkedSetOf<Box>()
        fun visit(node: UiNode, row: Box?, insideList: Boolean) {
            // Scrolling the platform list moves this whole row without acting on it.
            if (insideList && node.viewId == NOTIFICATION_ROW) return
            val currentRow = if (node.viewId == NOTIFICATION_ROW) node.bounds else row
            if (node.packageName == ownPackage || node.notificationMarker) {
                bounds += currentRow ?: node.bounds
            }
            node.children.forEach { visit(it, currentRow, insideList || node === movingList) }
        }
        windows.filter { it.packageName == SYSTEM_UI }.forEach { it.root?.let { root -> visit(root, null, false) } }
        return bounds.toList()
    }

    internal fun ownNotificationIn(windows: List<UiWindow>, ownPackage: String, area: Box) =
        ownNotificationBounds(windows, ownPackage).any { !it.intersect(area).isEmpty }

    /** An opaque front shade can end the content traversal before a fully covered app window. */
    internal fun completeFullScreenShade(windows: List<UiWindow>, receiverId: Int, screen: Box): Boolean {
        val front = windows.singleOrNull() ?: return false
        return front.id == receiverId && front.kind == WindowKind.SYSTEM && front.packageName == SYSTEM_UI &&
            !screen.isEmpty && front.bounds.intersect(screen) == screen && front.root?.subtreeReadComplete == true
    }

    /** A verified native scroll can move rows only through their enclosing SystemUI list. */
    internal fun nativeNotificationListAllowsScroll(windows: List<UiWindow>, ownPackage: String, ref: Int, area: Box): Boolean {
        fun findList(node: UiNode): UiNode? {
            if (node.viewId == NOTIFICATION_ROW || node.packageName == ownPackage || node.notificationMarker) return null
            if (node.ref == ref) return node.takeIf { it.scrollable && it.packageName == SYSTEM_UI }
            return node.children.firstNotNullOfOrNull(::findList)
        }
        val list = windows.asSequence().filter { it.kind == WindowKind.SYSTEM && it.packageName == SYSTEM_UI }
            .firstNotNullOfOrNull { it.root?.let(::findList) } ?: return false
        fun containsRow(node: UiNode): Boolean =
            node.viewId == NOTIFICATION_ROW || node.children.any(::containsRow)
        if (!list.children.any(::containsRow)) return false
        return ownNotificationBounds(windows, ownPackage, list).none {
            !it.intersect(area).isEmpty || !it.intersect(list.bounds).isEmpty
        }
    }

    /** Target lookup only. Scroll rechecks the live node and windows before native dispatch. */
    internal fun ownNotificationBlocksTarget(windows: List<UiWindow>, ownPackage: String, ref: Int, area: Box,
                                             nativeListScroll: Boolean): Boolean =
        ownNotificationAt(windows, ownPackage, area.centerX, area.centerY) &&
            (!nativeListScroll || !nativeNotificationListAllowsScroll(windows, ownPackage, ref, area))

    internal fun ownNotificationAt(windows: List<UiWindow>, ownPackage: String, x: Int, y: Int,
                                   x2: Int = x, y2: Int = y): Boolean =
        ownNotificationBounds(windows, ownPackage).any { it.intersectsSegment(x, y, x2, y2) }


    /** Whole packages that only ever show install / permission / security UI. */
    val packages: Set<String> = setOf(
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.miui.packageinstaller",
        "com.samsung.android.packageinstaller", "com.oplus.packageinstaller", "com.coloros.packageinstaller",
        "com.android.permissioncontroller", "com.google.android.permissioncontroller",
        "com.lbe.security.miui", "com.miui.securitycenter", "com.miui.securityadd",
        "com.coloros.securitypermission", "com.oplus.securitypermission", "com.coloros.safecenter", "com.oplus.safecenter",
        "com.iqoo.secure", "com.vivo.permissionmanager", "com.vivo.safecenter",
        "com.huawei.systemmanager", "com.hihonor.systemmanager", "com.huawei.securitymgr",
        "com.android.settings.intelligence",
    )

    /** Settings apps: protected only on the pages whose title matches [titleWords]. */
    val settingsPackages: Set<String> = setOf(
        "com.android.settings", "com.miui.settings", "com.coloros.settings", "com.oplus.settings",
        "com.vivo.settings", "com.huawei.settings", "com.hihonor.settings", "com.samsung.android.settings",
    )

    val titleWords: List<String> = listOf(
        // l10n:keep external UI matcher
        "无障碍", "辅助功能", "开发者选项", "开发人员选项", "设备管理", "权限", "安装未知应用", "未知来源",
        // l10n:keep external UI matcher
        "安装外部来源", "特殊应用权限", "锁屏", "屏幕锁定", "密码", "指纹", "人脸", "生物识别", "安全", "隐私",
        "Accessibility", "Developer options", "Device admin", "Permission", "Install unknown", "Security", "Privacy",
    )

    /**
     * [titles]: the window title and [titleTexts] — where Settings names the page it shows.
     */
    fun isProtected(packageName: String?, titles: List<String>): Boolean {
        if (packageName == null) return false
        if (packageName in packages) return true
        if (packageName !in settingsPackages) return false
        return titles.any { t -> titleWords.any { t.contains(it, ignoreCase = true) } }
    }

    /** The title list covers English and simplified Chinese. Other Settings locales keep the whole page protected. */
    internal fun supportsSettingsTitles(locale: Locale?, likelyScript: (Locale) -> String): Boolean {
        if (locale == null) return false
        if (locale.language == "en") return true
        if (locale.language != "zh" || locale.country in listOf("TW", "HK", "MO")) return false
        return locale.script.ifEmpty { likelyScript(locale) } == "Hans"
    }

    /**
     * Where a page names itself: headings in the top 30% of the screen, and texts in the top
     * 20% that are not inside a scrollable (list rows scrolled up under the toolbar are
     * content, not the title — Settings' home list says "Security & privacy" there).
     */
    fun titleTexts(root: UiNode?, screenHeight: Int, limit: Int = 8): List<String> {
        val out = mutableListOf<String>()
        fun walk(n: UiNode, inScroll: Boolean): Boolean {
            val text = (n.text ?: n.desc)?.takeIf { it.isNotBlank() && !n.editable }
            if (text != null && ((n.heading && n.bounds.centerY < screenHeight * 0.3) || (!inScroll && n.bounds.centerY < screenHeight * 0.2))) {
                out += text
                if (out.size == limit) return true
            }
            return n.children.any { walk(it, inScroll || n.scrollable) }
        }
        if (limit > 0) root?.let { walk(it, false) }
        return out
    }
}
