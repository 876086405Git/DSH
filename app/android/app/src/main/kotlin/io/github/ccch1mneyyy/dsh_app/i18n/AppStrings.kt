package io.github.ccch1mneyyy.dsh_app.i18n

import android.content.Context
import android.content.res.Configuration
import androidx.annotation.PluralsRes
import androidx.annotation.StringRes
import java.util.Locale

/**
 * Native text in the language the app shows (设置 → 语言), not the system's.
 *
 * The Flutter side stores the choice in SharedPreferences as `app_language`
 * (`system` / `zh` / `en` / `ja` / `ru` / `es` / `ko`, lib/state/locale_state.dart);
 * here it is `flutter.app_language` in `FlutterSharedPreferences`. `values/` holds
 * English, and `values-{zh,ja,ru,es,ko}/` hold the localized catalogs, so "follow the
 * system" is plain Android resource resolution with English fallback for unsupported
 * system languages, matching AppLocale.resolve in Dart.
 */
object AppStrings {
    /** The app's name as the phone shows it (`android:label` in AndroidManifest.xml), in every
     *  language: notification titles and their fallbacks. */
    const val APP_NAME = "DSH Go"

    private const val PREFS = "FlutterSharedPreferences"
    private const val KEY = "flutter.app_language"

    private val LOCALES: Map<String, Locale> = mapOf(
        "zh" to Locale.SIMPLIFIED_CHINESE,
        "en" to Locale.ENGLISH,
        "ja" to Locale.JAPANESE,
        "ru" to Locale("ru"),
        "es" to Locale("es"),
        "ko" to Locale.KOREAN,
    )

    @Volatile private var cache: Pair<String, Context>? = null

    /** Normalizes a raw locale tag to one of the 6 supported app language codes, or null. */
    fun supportedLanguage(raw: String?): String? {
        val code = raw?.trim()?.lowercase(Locale.ROOT)?.substringBefore('-')?.substringBefore('_') ?: return null
        return code.takeIf { it in LOCALES }
    }

    /** `zh`, `en`, `ja`, `ru`, `es`, `ko`, or null to follow the system. */
    fun language(ctx: Context): String? =
        supportedLanguage(
            (ctx.applicationContext ?: ctx)
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY, null),
        )

    /** True for non-Chinese locales where bilingual-only assets fall back to English. */
    fun isEnglish(ctx: Context): Boolean =
        context(ctx).resources.configuration.locales[0].language != "zh"

    /** A context whose resources are in the app language. */
    fun context(ctx: Context): Context {
        val app = ctx.applicationContext ?: ctx
        val lang = language(app) ?: return app
        cache?.let { (l, c) -> if (l == lang) return c }
        val locale = LOCALES[lang] ?: return app
        val config = Configuration(app.resources.configuration).apply { setLocale(locale) }
        return app.createConfigurationContext(config).also { cache = lang to it }
    }

    fun get(ctx: Context, @StringRes id: Int): String = context(ctx).getString(id)

    fun get(ctx: Context, @StringRes id: Int, vararg args: Any): String = context(ctx).getString(id, *args)

    /** Resolves [id] using an explicit [localeOverride] when supported, else [get]. */
    fun getForLocale(ctx: Context, localeOverride: String?, @StringRes id: Int): String {
        val lang = supportedLanguage(localeOverride) ?: return get(ctx, id)
        val app = ctx.applicationContext ?: ctx
        val locale = LOCALES[lang] ?: return get(ctx, id)
        val config = Configuration(app.resources.configuration).apply { setLocale(locale) }
        return app.createConfigurationContext(config).getString(id)
    }

    fun plural(ctx: Context, @PluralsRes id: Int, count: Int, vararg args: Any): String =
        context(ctx).resources.getQuantityString(id, count, *args)
}
