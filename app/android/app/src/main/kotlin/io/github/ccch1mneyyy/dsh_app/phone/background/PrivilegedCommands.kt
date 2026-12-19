package io.github.ccch1mneyyy.dsh_app.phone.background

/** The shell commands the ADB and root paths run: fixed text plus the APK paths ApplicationInfo gives. */
object PrivilegedCommands {
    fun appProcess(sourceDir: String, splitSourceDirs: List<String> = emptyList()): String =
        appProcessFor(PrivilegedDisplayMain::class.java.name, sourceDir, splitSourceDirs)

    fun appProcessFor(mainClass: String, sourceDir: String, splitSourceDirs: List<String> = emptyList()): String {
        require(mainClass.matches(Regex("[A-Za-z0-9_.$]+")))
        val paths = listOf(sourceDir) + splitSourceDirs
        require(paths.all { it.startsWith('/') && '\u0000' !in it && ':' !in it })
        return "CLASSPATH=${quote(paths.joinToString(":"))} exec /system/bin/app_process /system/bin $mainClass"
    }

    private fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
}

/** `su -c` takes exactly one shell command on Magisk, KernelSU and APatch. */
object RootCommands {
    fun appProcess(sourceDir: String, splitSourceDirs: List<String> = emptyList()): List<String> =
        appProcessFor(PrivilegedDisplayMain::class.java.name, sourceDir, splitSourceDirs)

    fun appProcessFor(mainClass: String, sourceDir: String, splitSourceDirs: List<String> = emptyList()): List<String> =
        listOf("su", "-c", PrivilegedCommands.appProcessFor(mainClass, sourceDir, splitSourceDirs))
}
