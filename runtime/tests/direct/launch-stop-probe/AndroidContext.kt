package android.content

import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController

/** Only the preferences and application-context boundary consumed by LaunchStart. */
class Context {
    val applicationContext: Context get() = this
    val preferences = SharedPreferences()
    lateinit var controller: RuntimeController
    fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
        check(name == "FlutterSharedPreferences" && mode == MODE_PRIVATE)
        return preferences
    }
    companion object { const val MODE_PRIVATE = 0 }
}

class SharedPreferences {
    var autoStart = true
    fun getBoolean(key: String, fallback: Boolean): Boolean = when (key) {
        "flutter.auto_start_local" -> autoStart
        else -> fallback
    }
}
