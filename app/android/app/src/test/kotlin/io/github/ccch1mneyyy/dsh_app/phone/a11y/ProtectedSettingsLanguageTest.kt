package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.util.Locale
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtectedSettingsLanguageTest {
    @Test fun scriptlessChineseUsesThePlatformsLikelyScript() {
        val locale = Locale.forLanguageTag("zh-US")
        assertFalse(ProtectedPages.supportsSettingsTitles(locale) { "Hant" })
        assertTrue(ProtectedPages.supportsSettingsTitles(locale) { "Hans" })
    }

    @Test fun explicitLanguageAndScriptNeedNoScriptInference() {
        for (tag in listOf("en-GB", "zh-Hans-CN", "zh-Hans-SG")) {
            assertTrue(tag, ProtectedPages.supportsSettingsTitles(Locale.forLanguageTag(tag)) { error(tag) })
        }
        for (tag in listOf("fr", "zh-Hant-CN", "zh-TW", "zh-Hans-HK", "zh-MO")) {
            assertFalse(tag, ProtectedPages.supportsSettingsTitles(Locale.forLanguageTag(tag)) { error(tag) })
        }
        assertFalse(ProtectedPages.supportsSettingsTitles(null) { error("missing locale") })
    }
}
