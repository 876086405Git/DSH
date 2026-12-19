import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProps = Properties().apply {
    rootProject.file("key.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

// Debug builds use the release key only when it is all there; they are never the build
// that should stop over a half-filled key.properties.
// A password may be nothing but spaces; a path or an alias may not.
val hasWholeReleaseKey = listOf("storeFile", "keyAlias").all { !keyProps.getProperty(it).isNullOrBlank() } &&
    listOf("storePassword", "keyPassword").all { !keyProps.getProperty(it).isNullOrEmpty() } &&
    file(keyProps.getProperty("storeFile")).exists()

// Side-by-side builds:
// - `--side` (DSH_SIDE_BUILD=1): local dev/test build (.test, "DSH Go 测试").
// - `--run`  (DSH_RUN_BUILD=1): public preview track (.run, "DSH Run", own icon tint & update feed).
// Both install next to the released app with the same signing key.
val sideBuild = providers.environmentVariable("DSH_SIDE_BUILD").orNull == "1"
val runBuild = providers.environmentVariable("DSH_RUN_BUILD").orNull == "1"
check(!(sideBuild && runBuild)) { "DSH_SIDE_BUILD and DSH_RUN_BUILD cannot both be 1" }
val variantSuffix = when {
    runBuild -> ".run"
    sideBuild -> ".test"
    else -> ""
}
// Static shortcuts name their target package literally; side/run
// resources get a copy naming their own, and run builds also get a distinct
// warm amber adaptive-icon background (registered further down).
abstract class VariantResources : DefaultTask() {
    @get:InputFile abstract val sourceShortcuts: RegularFileProperty
    @get:Input abstract val suffix: Property<String>
    @get:Input abstract val generateRunIconBackground: Property<Boolean>
    @get:OutputDirectory abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val main = "android:targetPackage=\"io.github.ccch1mneyyy.dsh_app\""
        val text = sourceShortcuts.get().asFile.readText()
        check(main in text) { "shortcuts.xml no longer names the package as $main" }
        val root = outputDir.get().asFile
        val xmlDir = root.resolve("xml")
        xmlDir.mkdirs()
        xmlDir.resolve("shortcuts.xml").writeText(
            text.replace(main, "android:targetPackage=\"io.github.ccch1mneyyy.dsh_app${suffix.get()}\""))
        if (generateRunIconBackground.get()) {
            val drawableDir = root.resolve("drawable")
            drawableDir.mkdirs()
            drawableDir.resolve("ic_launcher_background.xml").writeText(
                """
                <?xml version="1.0" encoding="utf-8"?>
                <!-- DSH Run adaptive launcher background: warm amber-coral gradient to distinguish from DSH Go's blue. -->
                <vector xmlns:android="http://schemas.android.com/apk/res/android"
                    xmlns:aapt="http://schemas.android.com/aapt"
                    android:width="108dp"
                    android:height="108dp"
                    android:viewportWidth="108"
                    android:viewportHeight="108">
                    <path android:pathData="M0,0h108v108h-108z">
                        <aapt:attr name="android:fillColor">
                            <gradient
                                android:type="linear"
                                android:startX="7.57"
                                android:startY="-5.87"
                                android:endX="100.43"
                                android:endY="113.87">
                                <item android:offset="0" android:color="#FFF5A26B" />
                                <item android:offset="1" android:color="#FFD94E28" />
                            </gradient>
                        </aapt:attr>
                    </path>
                </vector>
                """.trimIndent() + "\n"
            )
        }
    }
}

// Per-ABI runtime bundles produced by runtime/build-runtime.sh.
val runtimeOut = rootProject.file("../../runtime/out")
// libtawcroot.so for the opt-in tawcroot launch method (runtime/tawcroot/build.py; missing = unavailable).
val tawcrootOut = rootProject.file("../../runtime/out-tawcroot")
// libdsh-pty.so for interactive UID 0 PTY sessions (runtime/root-pty/build.py; missing = unavailable).
val rootPtyOut = rootProject.file("../../runtime/out-root-pty")

// versionCode is the build minute, same encoding as tooling/build_number.py:
// (year - 2026) * 10^8 + MMDDhhmm at UTC+8. tooling/build-apk.sh passes it as
// --build-number; this covers builds that skip the script (flutter run, the
// IDE), where pubspec's `+1` placeholder would be a downgrade and make
// `flutter run` uninstall the installed app, data included.
fun buildMinuteVersionCode(): Int {
    val t = OffsetDateTime.now(ZoneOffset.ofHours(8))
    return (t.year - 2026) * 100_000_000 + t.monthValue * 1_000_000 + t.dayOfMonth * 10_000 + t.hour * 100 + t.minute
}

android {
    namespace = "io.github.ccch1mneyyy.dsh_app"
    compileSdk = flutter.compileSdkVersion
    // The device tests under src/androidTest are AndroidTestCase tests; these platform libraries
    // carry that API (no longer in android.jar). Device-test classpath only.
    useLibrary("android.test.base")
    useLibrary("android.test.runner")
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "io.github.ccch1mneyyy.dsh_app"
        if (variantSuffix.isNotEmpty()) applicationIdSuffix = variantSuffix
        manifestPlaceholders["appLabel"] = when {
            runBuild -> "DSH Run"
            sideBuild -> "DSH Go 测试"
            else -> "DSH Go"
        }
        // java.nio.file (symlinks while unpacking the rootfs) needs API 26.
        minSdk = 26
        // Target 28 like Termux, so the API 29+ exec restriction on app-private
        // files does not apply to binaries inside the rootfs.
        targetSdk = 28
        versionCode = flutter.versionCode.takeIf { it > 1 } ?: buildMinuteVersionCode()
        versionName = flutter.versionName
    }

    flavorDimensions += "abi"
    productFlavors {
        create("arm64") {
            dimension = "abi"
            ndk { abiFilters += "arm64-v8a" }
        }
        create("x64") {
            dimension = "abi"
            ndk { abiFilters += "x86_64" }
        }
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(File(tawcrootOut, "jniLibs"))
            jniLibs.srcDir(File(rootPtyOut, "jniLibs"))
        }
        getByName("arm64") {
            assets.srcDir(File(runtimeOut, "arm64-v8a/assets"))
            jniLibs.srcDir(File(runtimeOut, "arm64-v8a/jniLibs"))
        }
        getByName("x64") {
            assets.srcDir(File(runtimeOut, "x86_64/assets"))
            jniLibs.srcDir(File(runtimeOut, "x86_64/jniLibs"))
        }
    }

    packaging {
        // proot and friends ship as lib*.so; they must be extracted to
        // nativeLibraryDir so they can be executed.
        jniLibs {
            useLegacyPackaging = true
            // sherpa_onnx_android_* 1.13.4 and ORT Android 1.27.0 each ship an ORT 1.27.0
            // (sherpa's own build): either serves both, with the same exports.
            pickFirsts += "**/libonnxruntime.so"
            // Dart uses the Sherpa C API; the C++ wrapper has no app consumer.
            excludes += "lib/*/libsherpa-onnx-cxx-api.so"
            // Keep the Termux binaries byte-identical to runtime/out (their hashes are in the manifest).
            keepDebugSymbols += listOf("**/libproot.so", "**/libproot-loader.so", "**/libtalloc.so", "**/libandroid-shmem.so", "**/libtawcroot.so", "**/libdsh-pty.so")
        }
        // BouncyCastle's Picnic signature tables (1.2 MB compressed): nothing here registers the PQC provider.
        resources.excludes += listOf(
            "org/bouncycastle/pqc/crypto/picnic/lowmcL1.bin.properties",
            "org/bouncycastle/pqc/crypto/picnic/lowmcL3.bin.properties",
            "org/bouncycastle/pqc/crypto/picnic/lowmcL5.bin.properties",
            "DebugProbesKt.bin",
            "META-INF/*.version",
            "kotlin-tooling-metadata.json",
        )
    }

    lint {
        // targetSdk 28 is deliberate (see docs/architecture.md); not a Play build.
        disable += "ExpiredTargetSdkVersion"
    }

    androidResources {
        noCompress += listOf("gz", "xz", "zst", "tar")
    }

    signingConfigs {
        if (!keyProps.isEmpty) {
            create("release") {
                storeFile = keyProps.getProperty("storeFile")?.let { file(it) }
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
                // All three schemes: AGP drops v1 for minSdk 24+, but some installers and
                // security scanners on Chinese ROMs still read the JAR signature.
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        debug {
            // tooling/dev-run.sh installs debug over the release build on a phone, data
            // kept: Android only allows that with the same key.
            if (hasWholeReleaseKey) signingConfig = signingConfigs.getByName("release")
        }
        release {
            // Use the release key when configured; local builds without key.properties fall back to debug.
            signingConfig = signingConfigs.getByName(if (keyProps.isEmpty) "debug" else "release")
            // Ours on top of Flutter's: phone control's privileged process and
            // its TLS libraries are reached by class name (see the file).
            proguardFiles("proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// bcpkix asks for [1.81,1.82) of these, which takes a version listing from Maven Central on
// every fresh build and fails the build when that one request does.
configurations.configureEach {
    resolutionStrategy.force("org.bouncycastle:bcutil-jdk15to18:1.81", "org.bouncycastle:bcprov-jdk15to18:1.81")
}

// Local JVM tests need the desktop JNI library, not Android's classes.jar.
configurations.matching { it.name.endsWith("UnitTestRuntimeClasspath") }.configureEach {
    exclude(group = "com.microsoft.onnxruntime", module = "onnxruntime-android")
}

dependencies {
    // MIT. 1.27.0 exactly: sherpa-onnx 1.13.4 (pubspec.yaml) links ORT 1.27.0's symbols.
    // 1.23.2 crashed on Snapdragon 8 Elite with Android 16 (SME, onnxruntime#27884).
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.27.0")
    testImplementation("com.microsoft.onnxruntime:onnxruntime:1.27.0")
    // Bundled Chinese OCR. SDK statistics disclosed separately; initialization is opt-in per use.
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    testImplementation("junit:junit:4.13.2")
    // Android stubs do not implement JSONObject in local JVM upgrade tests.
    testImplementation("org.json:json:20240303")

    // .tar.xz support for the rootfs bundle.
    implementation("org.tukaani:xz:1.10")

    // 不打扰模式 (phone/background): a shell-uid privileged display via Shizuku or self-ADB.
    implementation("dev.rikka.shizuku:api:13.1.5")       // MIT
    implementation("dev.rikka.shizuku:provider:13.1.5")  // MIT
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1") // used under its Apache-2.0 option; pulls in spake2-android (LGPL-3.0)
    implementation("org.conscrypt:conscrypt-android:2.8.0")         // Apache-2.0: libadb TLS/pairing
    // MIT: self-signed adb client cert. The same jdk15to18 family libadb-android
    // pulls in (bcprov-jdk15to18:1.81); adding jdk18on next to it duplicates every class.
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.81")
    implementation("androidx.webkit:webkit:1.15.0") // Apache-2.0: web islands' force dark (webview_flutter's own version)
    // Apache-2.0: the app's clips (launch/LaunchClipPlugin.kt). Its one-item repeat buffers the
    // next round before the seam, so a video wallpaper loops without a pause; MediaPlayer's didn't.
    implementation("androidx.media3:media3-exoplayer:1.8.0")
}

if (variantSuffix.isNotEmpty()) {
    val variantResources = tasks.register<VariantResources>("variantResources") {
        sourceShortcuts.set(file("src/main/res/xml/shortcuts.xml"))
        suffix.set(variantSuffix)
        generateRunIconBackground.set(runBuild)
        outputDir.set(layout.buildDirectory.dir(if (runBuild) "generated/run-res" else "generated/side-res"))
    }
    // Generated resources sit above main's for every side/run variant.
    androidComponents.onVariants(androidComponents.selector().all()) { variant ->
        variant.sources.res?.addGeneratedSourceDirectory(variantResources, VariantResources::outputDir)
    }
}

// Test classes share no files or ports, and each fork is its own JVM. Half the cores:
// a fork per core starved the timing-sensitive concurrency tests on a 4-core runner.
tasks.withType<Test>().configureEach {
    maxParallelForks = (Runtime.getRuntime().availableProcessors() / 2).coerceAtLeast(1)
}
