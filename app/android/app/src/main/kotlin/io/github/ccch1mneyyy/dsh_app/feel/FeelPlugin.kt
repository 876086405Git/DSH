package io.github.ccch1mneyyy.dsh_app.feel

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * 声音与触感: MethodChannel `dsh/feel` (lib/feel/feel.dart).
 *
 * Every haptic is a few beats (lib/feel/feel_patterns.dart): when, how strong, how sharp, and for a
 * swell how long it builds. `patterns` hands them all over once; `haptic` plays one by name, built
 * the finest way the phone can:
 *
 *   Android 12+ with composition primitives (a linear motor): a tap is CLICK or TICK when sharp,
 *   THUD or LOW_TICK when round, scaled by strength; a swell is QUICK_RISE or SLOW_RISE ending where
 *   it should. Each primitive's real length (getPrimitiveDurations) places the next one. Android 11
 *   is left out: its arePrimitivesSupported says yes to everything, and an unsupported primitive
 *   plays nothing at all.
 *   Amplitude control: a waveform, a short pulse per tap (shorter when sharp) and a ramp per swell.
 *   Otherwise (Android 10+): the predefined effect closest to the pattern.
 *
 * Vibrations carry the touch usage, so the system's touch-feedback strength (and its off switch)
 * applies. Before Android 10 `probe` says no and Dart keeps Flutter's own HapticFeedback.
 *
 * Sounds are short WAVs the Dart side writes to the cache; they play as sonification (the system
 * stream) and stay quiet while the ringer is on silent or vibrate.
 */
class FeelPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var methods: MethodChannel
    private lateinit var context: Context
    private var vibrator: Vibrator? = null

    /** The last haptic started, and until when (uptime ms) it may still be playing. */
    private var lastHaptic: String? = null
    private var lastHapticUntil = 0L
    private var pool: SoundPool? = null
    private val sounds = HashMap<String, Int>()
    private val ready = HashSet<Int>()

    /** The last stream each sound started, so [stop] can cut it short. */
    private val playing = HashMap<String, Int>()

    /** Sounds asked for while still decoding, by load id: the name and when (uptime ms). */
    private val wanted = HashMap<Int, Pair<String, Long>>()
    private val patterns = HashMap<String, List<Beat>>()
    private val effects = HashMap<String, VibrationEffect>()
    private var primitives: Primitives? = null

    /** One beat: ms from the start, 0–1 strength, 0–1 sharpness, and a swell's length in ms (0: a tap). */
    private data class Beat(val at: Int, val intensity: Float, val sharpness: Float, val swell: Int)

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
        playing.clear()
        wanted.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> result.success(
                mapOf(
                    "haptics" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && vibrator?.hasVibrator() == true),
                    "sounds" to true,
                ),
            )
            "patterns" -> {
                (call.arguments as? Map<*, *>)?.let(::setPatterns)
                result.success(null)
            }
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
            "stop" -> {
                (call.arguments as? String)?.let(::stop)
                result.success(null)
            }
            "stopPending" -> {
                // The app left the front: a sound still decoding doesn't start behind it.
                wanted.clear()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun setPatterns(raw: Map<*, *>) {
        patterns.clear()
        effects.clear()
        for ((name, beats) in raw) {
            if (name !is String || beats !is List<*>) continue
            patterns[name] = beats.mapNotNull { beat ->
                val values = (beat as? List<*>)?.map { (it as? Number)?.toFloat() ?: return@mapNotNull null }
                if (values == null || values.size != 4) return@mapNotNull null
                Beat(values[0].roundToInt(), values[1].coerceIn(0f, 1f), values[2].coerceIn(0f, 1f), values[3].roundToInt())
            }.sortedBy { it.at }
        }
    }

    private fun vibrate(name: String) {
        val vibrator = vibrator ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val effect = effects.getOrPut(name) { build(vibrator, patterns[name] ?: return) ?: return }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, SONIFICATION)
        }
        lastHaptic = name
        lastHapticUntil = SystemClock.uptimeMillis() + (patterns[name]?.maxOfOrNull { it.at + it.swell } ?: 0) + 150
    }

    private fun build(vibrator: Vibrator, beats: List<Beat>): VibrationEffect? {
        if (beats.isEmpty()) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) composed(vibrator, beats)?.let { return it }
        if (vibrator.hasAmplitudeControl()) return waveform(beats)
        return predefined(beats)
    }

    /** What the motor can play, asked once (reliable from Android 12). */
    @RequiresApi(Build.VERSION_CODES.S)
    private class Primitives(vibrator: Vibrator) {
        private val ids = intArrayOf(
            VibrationEffect.Composition.PRIMITIVE_CLICK,
            VibrationEffect.Composition.PRIMITIVE_TICK,
            VibrationEffect.Composition.PRIMITIVE_THUD,
            VibrationEffect.Composition.PRIMITIVE_LOW_TICK,
            VibrationEffect.Composition.PRIMITIVE_QUICK_RISE,
            VibrationEffect.Composition.PRIMITIVE_SLOW_RISE,
        )
        private val supported = ids.zip(vibrator.arePrimitivesSupported(*ids).toList()).toMap()
        private val lengths = ids.zip(vibrator.getPrimitiveDurations(*ids).toList()).toMap()

        fun has(id: Int) = supported[id] == true
        fun length(id: Int) = lengths[id] ?: 0
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun composed(vibrator: Vibrator, beats: List<Beat>): VibrationEffect? {
        val motor = primitives ?: Primitives(vibrator).also { primitives = it }
        val click = VibrationEffect.Composition.PRIMITIVE_CLICK
        val tick = VibrationEffect.Composition.PRIMITIVE_TICK
        if (!motor.has(click) || !motor.has(tick)) return null
        // Round taps want the low primitives; a motor without them plays the crisp ones instead.
        fun tap(beat: Beat): Pair<Int, Float> {
            val light = beat.intensity < 0.45f
            val round = beat.sharpness < 0.5f
            val id = when {
                round && light && motor.has(VibrationEffect.Composition.PRIMITIVE_LOW_TICK) ->
                    VibrationEffect.Composition.PRIMITIVE_LOW_TICK
                round && !light && motor.has(VibrationEffect.Composition.PRIMITIVE_THUD) ->
                    VibrationEffect.Composition.PRIMITIVE_THUD
                light -> tick
                else -> click
            }
            // The light primitives are faint at their own full scale: a light beat sits higher in it.
            val scale = if (light) (beat.intensity * 1.8f).coerceIn(0.2f, 1f) else beat.intensity.coerceIn(0.2f, 1f)
            return id to scale
        }
        val composition = VibrationEffect.startComposition()
        var cursor = 0 // where the last primitive ends, ms
        var added = 0
        for ((index, beat) in beats.withIndex()) {
            val (id, scale, start) = if (beat.swell > 0) {
                val rise = if (beat.swell >= 250) VibrationEffect.Composition.PRIMITIVE_SLOW_RISE else VibrationEffect.Composition.PRIMITIVE_QUICK_RISE
                if (!motor.has(rise)) continue
                // The swell ends where it should, however long this motor's rise is...
                val from = max(beat.at, beat.at + beat.swell - motor.length(rise))
                // ...or is left out if it would run into the next beat: the taps keep time with the sound.
                val next = beats.getOrNull(index + 1)
                if (next != null && max(cursor, from) + motor.length(rise) > next.at) continue
                Triple(rise, beat.intensity.coerceIn(0.1f, 1f), from)
            } else {
                val (id, scale) = tap(beat)
                Triple(id, scale, beat.at)
            }
            composition.addPrimitive(id, scale, max(0, start - cursor))
            cursor = max(cursor, start) + motor.length(id)
            added++
        }
        return if (added == 0) null else composition.compose()
    }

    /** A pulse per tap (sharp: shorter and harder), a ramp per swell. */
    private fun waveform(beats: List<Beat>): VibrationEffect {
        val timings = ArrayList<Long>()
        val amplitudes = ArrayList<Int>()
        var cursor = 0
        fun hold(ms: Int, amplitude: Int) {
            if (ms <= 0) return
            timings.add(ms.toLong())
            amplitudes.add(amplitude)
            cursor += ms
        }
        for (beat in beats) {
            hold(beat.at - cursor, 0)
            if (beat.swell > 0) {
                val steps = 4
                val each = max(1, beat.swell / steps)
                for (step in 1..steps) hold(each, amplitude(beat.intensity * step / steps))
            } else {
                hold(if (beat.sharpness >= 0.5f) 12 else 22, amplitude(beat.intensity))
            }
        }
        return VibrationEffect.createWaveform(timings.toLongArray(), amplitudes.toIntArray(), -1)
    }

    private fun amplitude(intensity: Float) = (intensity.coerceIn(0f, 1f) * 255).roundToInt().coerceIn(1, 255)

    /** The phone maker's own effect nearest the pattern. */
    private fun predefined(beats: List<Beat>): VibrationEffect? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val taps = beats.filter { it.swell == 0 }
        val strongest = taps.maxOfOrNull { it.intensity } ?: return null
        val id = when {
            taps.size > 1 -> VibrationEffect.EFFECT_DOUBLE_CLICK
            strongest >= 0.75f -> VibrationEffect.EFFECT_HEAVY_CLICK
            strongest >= 0.45f -> VibrationEffect.EFFECT_CLICK
            else -> VibrationEffect.EFFECT_TICK
        }
        return VibrationEffect.createPredefined(id)
    }

    private fun load(files: Map<String, String>) {
        val player = pool ?: SoundPool.Builder()
            .setMaxStreams(4)
            .setAudioAttributes(SONIFICATION)
            .build()
            .also { created ->
                created.setOnLoadCompleteListener { player, id, status ->
                    val want = wanted.remove(id)
                    if (status != 0) return@setOnLoadCompleteListener
                    ready.add(id)
                    // Asked for while it decoded (the launch sound, right after `load`): still in time?
                    if (want != null && SystemClock.uptimeMillis() - want.second <= LATE_MS) {
                        start(player, want.first, id)
                    }
                }
                pool = created
            }
        for ((name, path) in files) {
            if (name in sounds) continue
            sounds[name] = player.load(path, 1)
        }
    }

    private fun play(name: String) {
        val player = pool ?: return
        val id = sounds[name] ?: return
        if (id !in ready) {
            // `load` answers before SoundPool has decoded: the sound starts once it has, if still in time.
            wanted[id] = name to SystemClock.uptimeMillis()
            return
        }
        start(player, name, id)
    }

    private fun start(player: SoundPool, name: String, id: Int) {
        val audio = context.getSystemService(AudioManager::class.java)
        if (audio != null && audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        val stream = player.play(id, 1f, 1f, 1, 0, 1f)
        if (stream != 0) playing[name] = stream
    }

    /**
     * Cuts [name] short if it is still ringing, or keeps it from starting if it is still decoding
     * (the launch sound, when the launch screen is skipped); and the haptic of that name, if it is
     * the one still playing (the launch's runs over two seconds).
     */
    private fun stop(name: String) {
        if (lastHaptic == name && SystemClock.uptimeMillis() < lastHapticUntil) {
            vibrator?.cancel()
            lastHaptic = null
        }
        sounds[name]?.let { wanted.remove(it) }
        val stream = playing.remove(name) ?: return
        pool?.stop(stream)
    }

    companion object {
        private const val CHANNEL = "dsh/feel"

        /** How late a sound asked for while decoding may still start, ms. */
        private const val LATE_MS = 300L
        private val SONIFICATION: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }
}
