package io.github.ccch1mneyyy.dsh_app.feel

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 声音与触感: MethodChannel `dsh/feel` (lib/feel/feel.dart).
 *
 * Haptics use the vibrator directly instead of View.performHapticFeedback, whose CLOCK_TICK and
 * KEYBOARD_TAP many phones play faintly or not at all. A device with composition primitives
 * (Android 11+, a linear motor) gets them; otherwise the predefined effects (Android 10+), which
 * the phone maker tunes for its motor. Before Android 10 `probe` says no and Dart keeps Flutter's
 * own HapticFeedback. Vibrations carry the touch usage, so the system's touch-feedback strength
 * (and its off switch) applies to them.
 *
 * Sounds are short WAVs the Dart side writes to the cache; they play as sonification (the system
 * stream) and stay quiet while the ringer is on silent or vibrate.
 */
class FeelPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var methods: MethodChannel
    private lateinit var context: Context
    private var vibrator: Vibrator? = null
    private var pool: SoundPool? = null
    private val sounds = HashMap<String, Int>()
    private val ready = HashSet<Int>()
    private val primitives = HashMap<Int, Boolean>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            context.getSystemService(Vibrator::class.java)
        }
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        pool?.release()
        pool = null
        sounds.clear()
        ready.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> result.success(
                mapOf(
                    "haptics" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && vibrator?.hasVibrator() == true),
                    "sounds" to true,
                ),
            )
            "haptic" -> {
                (call.arguments as? String)?.let(::vibrate)
                result.success(null)
            }
            "load" -> {
                @Suppress("UNCHECKED_CAST")
                (call.arguments as? Map<String, String>)?.let(::load)
                result.success(null)
            }
            "play" -> {
                (call.arguments as? String)?.let(::play)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun vibrate(kind: String) {
        val vibrator = vibrator ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val effect = composed(vibrator, kind) ?: predefined(kind) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, SONIFICATION)
        }
    }

    /** Primitive, scale (0–1) and delay before it (ms), for each kind. */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun steps(kind: String): List<Triple<Int, Float, Int>>? {
        val click = VibrationEffect.Composition.PRIMITIVE_CLICK
        val tick = VibrationEffect.Composition.PRIMITIVE_TICK
        val s = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        return when (kind) {
            "tick" -> listOf(Triple(tick, 0.6f, 0))
            "tap" -> listOf(Triple(click, 0.5f, 0))
            "press" -> listOf(Triple(click, 0.85f, 0))
            "thud" -> listOf(if (s) Triple(VibrationEffect.Composition.PRIMITIVE_THUD, 0.9f, 0) else Triple(click, 1f, 0))
            "on" -> listOf(Triple(click, 0.6f, 0))
            "off" -> listOf(Triple(tick, 0.7f, 0))
            "success" -> listOf(Triple(click, 0.45f, 0), Triple(click, 0.9f, 90))
            "warning" -> listOf(Triple(click, 0.9f, 0), Triple(click, 0.5f, 120))
            "error" -> listOf(Triple(click, 1f, 0), Triple(click, 0.8f, 70), Triple(click, 0.6f, 70))
            "stream" -> listOf(if (s) Triple(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, 0.55f, 0) else Triple(tick, 0.3f, 0))
            else -> null
        }
    }

    private fun composed(vibrator: Vibrator, kind: String): VibrationEffect? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val steps = steps(kind) ?: return null
        val supported = steps.all { (id, _, _) ->
            primitives.getOrPut(id) { vibrator.arePrimitivesSupported(id).all { it } }
        }
        if (!supported) return null
        val composition = VibrationEffect.startComposition()
        for ((id, scale, delay) in steps) composition.addPrimitive(id, scale, delay)
        return composition.compose()
    }

    private fun predefined(kind: String): VibrationEffect? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val id = when (kind) {
            "tick", "off", "stream" -> VibrationEffect.EFFECT_TICK
            "tap", "on" -> VibrationEffect.EFFECT_CLICK
            "press", "thud" -> VibrationEffect.EFFECT_HEAVY_CLICK
            "success", "warning", "error" -> VibrationEffect.EFFECT_DOUBLE_CLICK
            else -> return null
        }
        return VibrationEffect.createPredefined(id)
    }

    private fun load(files: Map<String, String>) {
        val player = pool ?: SoundPool.Builder()
            .setMaxStreams(3)
            .setAudioAttributes(SONIFICATION)
            .build()
            .also { created ->
                created.setOnLoadCompleteListener { _, id, status -> if (status == 0) ready.add(id) }
                pool = created
            }
        for ((name, path) in files) {
            if (name in sounds) continue
            sounds[name] = player.load(path, 1)
        }
    }

    private fun play(name: String) {
        val player = pool ?: return
        val id = sounds[name]?.takeIf { it in ready } ?: return
        val audio = context.getSystemService(AudioManager::class.java)
        if (audio != null && audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        player.play(id, 1f, 1f, 1, 0, 1f)
    }

    companion object {
        private const val CHANNEL = "dsh/feel"
        private val SONIFICATION: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }
}
