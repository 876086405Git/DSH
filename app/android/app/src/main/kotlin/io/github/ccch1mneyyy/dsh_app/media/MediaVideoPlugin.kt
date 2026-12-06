package io.github.ccch1mneyyy.dsh_app.media

import android.app.Activity
import android.app.Application
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/**
 * Local materialized videos and sounds (app/lib/media/video.dart): MethodChannel `dsh/media_video`,
 * Media3's ExoPlayer onto a Flutter texture. Intentionally separate from launch playback.
 *
 * - `open {path, audio}` → `{texture, width, height, durationMs, rotation}` once prepared; `audio`
 *   accepts a file without a picture (width and height 0), otherwise that is `unsupported`.
 * - `play`, `pause`, `seek {positionMs}`, `speed {speed}`, `state` → `{positionMs, durationMs,
 *   playing}`, `close`: all by `texture`. One plays at a time; it takes audio focus and pauses
 *   when it loses it, when headphones come out, and when the app leaves the foreground.
 * - `poster {path}` → a small JPEG of the first frame, or null.
 */
class MediaVideoPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private lateinit var methods: MethodChannel
    private lateinit var textures: TextureRegistry
    private lateinit var app: Application
    private val main = Handler(Looper.getMainLooper())
    private val clips = HashMap<Long, Clip>()
    private val posterWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-video-poster").apply { isDaemon = true } }
    private val probing = AtomicBoolean(false)
    private var activity: Activity? = null
    private var foreground = false
    private var attached = false
    private class Clip(val producer: TextureRegistry.SurfaceProducer, val player: ExoPlayer) {
        var prepared = false
        var pending: MethodChannel.Result? = null
        var timeout: Runnable? = null
    }
    private val lifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(a: Activity) { if (a === activity) foreground = true }
        override fun onActivityPaused(a: Activity) { if (a === activity) { foreground = false; pauseAll() } }
        override fun onActivityCreated(a: Activity, state: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, state: Bundle) {}
        override fun onActivityDestroyed(a: Activity) { if (a === activity) closeAll() }
    }
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        app = binding.applicationContext as Application
        textures = binding.textureRegistry
        methods = MethodChannel(binding.binaryMessenger, "dsh/media_video").also { it.setMethodCallHandler(this) }
        attached = true
        app.registerActivityLifecycleCallbacks(lifecycle)
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        methods.setMethodCallHandler(null)
        app.unregisterActivityLifecycleCallbacks(lifecycle)
        closeAll()
        posterWorker.shutdownNow()
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) { activity = binding.activity }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivityForConfigChanges() { foreground = false; closeAll(); activity = null }
    override fun onDetachedFromActivity() = onDetachedFromActivityForConfigChanges()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "open") { open(call.argument<String>("path"), call.argument<Boolean>("audio") == true, result); return }
        if (call.method == "poster") { poster(call.argument<String>("path"), result); return }
        val id = call.argument<Number>("texture")?.toLong() ?: -1L
        if (call.method == "close") { close(id); result.success(null); return }
        val clip = clips[id]
        if (clip == null || !clip.prepared) { result.error("closed", "video is closed", null); return }
        val player = clip.player
        try {
            when (call.method) {
                "play" -> {
                    if (!foreground) { result.error("background", "app is not in foreground", null); return }
                    clips.values.filter { it !== clip && it.prepared }.forEach { runCatching { it.player.pause() } }
                    if (player.playbackState == Player.STATE_ENDED) player.seekTo(0)
                    player.play()
                    result.success(null)
                }
                "pause" -> { player.pause(); result.success(null) }
                "seek" -> {
                    player.seekTo(MediaVideos.seek(call.argument<Number>("positionMs")?.toLong() ?: 0, durationOf(player)))
                    result.success(null)
                }
                "speed" -> {
                    player.setPlaybackSpeed(MediaVideos.speed(call.argument<Number>("speed")?.toDouble()))
                    result.success(null)
                }
                "state" -> result.success(mapOf("positionMs" to player.currentPosition, "durationMs" to durationOf(player), "playing" to player.isPlaying))
                else -> result.notImplemented()
            }
        } catch (_: Exception) { close(id); result.error("playback", "video playback failed", null) }
    }

    private fun durationOf(player: ExoPlayer): Long = player.duration.let { if (it == C.TIME_UNSET || it < 0) 0L else it }

    private fun open(path: String?, audio: Boolean, result: MethodChannel.Result) {
        if (!MediaVideos.localFile(path)) { result.error("invalid", "a local video file is required", null); return }
        closeAll()
        var producer: TextureRegistry.SurfaceProducer? = null
        var player: ExoPlayer? = null
        try {
            val surface = textures.createSurfaceProducer().also { producer = it }
            // Focus is taken on play and given back on pause; a call or another app's sound pauses it.
            val p = ExoPlayer.Builder(app)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(if (audio) C.AUDIO_CONTENT_TYPE_MUSIC else C.AUDIO_CONTENT_TYPE_MOVIE)
                        .build(),
                    true,
                )
                .setHandleAudioBecomingNoisy(true)
                .build()
                .also { player = it }
            val id = surface.id()
            val clip = Clip(surface, p).also { it.pending = result }
            clips[id] = clip
            val timeout = Runnable { if (clip.pending != null) close(id, "timeout") }
            clip.timeout = timeout
            main.postDelayed(timeout, 20_000)
            surface.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() { if (clips[id] === clip) runCatching { p.setVideoSurface(surface.surface) } }
                override fun onSurfaceCleanup() {
                    if (clips[id] === clip) { pauseAll(); runCatching { p.clearVideoSurface() } }
                }
            })
            p.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(size: VideoSize) {
                    if (clips[id] === clip && size.width > 0 && size.height > 0) surface.setSize(size.width, size.height)
                }
                override fun onPlaybackStateChanged(state: Int) {
                    if (state != Player.STATE_READY || clip.prepared || clips[id] !== clip) return
                    val format = p.videoFormat
                    if (!audio && (format == null || format.width <= 0 || format.height <= 0)) { close(id, "unsupported"); return }
                    clip.prepared = true
                    clip.timeout?.let(main::removeCallbacks)
                    val pending = clip.pending
                    clip.pending = null
                    val (width, height) = displaySize(format)
                    // An image-backed texture is turned by the engine; a SurfaceTexture is drawn as decoded.
                    val rotation = if (format == null || surface.handlesCropAndRotation()) 0 else MediaVideos.rotation(format.rotationDegrees)
                    val opened = mapOf("texture" to id, "width" to width, "height" to height, "durationMs" to durationOf(p), "rotation" to rotation)
                    pending?.success(if (audio) opened + tags(p.mediaMetadata) else opened)
                }
                override fun onPlayerError(error: PlaybackException) {
                    if (clips[id] === clip) close(id, if (clip.prepared) "playback" else "unsupported")
                }
            })
            p.setMediaItem(MediaItem.fromUri(Uri.fromFile(File(path!!))))
            if (!audio) p.setVideoSurface(surface.surface)
            p.prepare()
        } catch (_: Exception) {
            val id = producer?.id()
            if (id != null && clips.containsKey(id)) close(id, "unsupported") else {
                runCatching { player?.release() }
                runCatching { producer?.release() }
                result.error("unsupported", "cannot open video", null)
            }
        }
    }

    /** What a sound file says about itself: title, artist, cover (unless huge). */
    private fun tags(meta: MediaMetadata): Map<String, Any> = buildMap {
        meta.title?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { put("title", it) }
        (meta.artist ?: meta.albumArtist)?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { put("artist", it) }
        meta.artworkData?.takeIf { it.isNotEmpty() && it.size <= 8 * 1024 * 1024 }?.let { put("artwork", it) }
    }

    /** As shown: turned a quarter when the file says so, stretched by its pixel shape. */
    private fun displaySize(format: Format?): Pair<Int, Int> {
        if (format == null || format.width <= 0 || format.height <= 0) return 0 to 0
        return MediaVideos.displaySize(format.width, format.height, format.rotationDegrees, format.pixelWidthHeightRatio)
    }

    private fun pauseAll() {
        clips.values.filter { it.prepared }.forEach { runCatching { it.player.pause() } }
    }
    private fun closeAll() { clips.keys.toList().forEach { close(it) } }
    private fun close(id: Long, code: String = "closed") {
        val clip = clips.remove(id) ?: return
        clip.timeout?.let(main::removeCallbacks)
        clip.pending?.error(code, "video unavailable", null)
        clip.pending = null
        runCatching { clip.player.release() }
        runCatching { clip.producer.release() }
    }

    private fun poster(path: String?, result: MethodChannel.Result) {
        if (!MediaVideos.localFile(path)) { result.error("invalid", "a local video file is required", null); return }
        // A broken platform decoder must not accumulate workers when cards scroll.
        if (!probing.compareAndSet(false, true)) { result.success(null); return }
        var answered = false
        val timeout = Runnable { if (!answered) { answered = true; result.error("timeout", "poster extraction timed out", null) } }
        main.postDelayed(timeout, 10_000)
        posterWorker.execute {
            val bytes = runCatching {
                val retriever = MediaMetadataRetriever()
                try {
                    FileInputStream(path!!).use { retriever.setDataSource(it.fd) }
                    val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                    val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                    if (w <= 0 || h <= 0) return@runCatching null
                    // API 26 cannot request a scaled frame: avoid a large full-resolution
                    // bitmap just for a scrolling card. Playback is still available.
                    if (Build.VERSION.SDK_INT < 27 && w.toLong() * h > 4_000_000L) return@runCatching null
                    val (pw, ph) = MediaVideos.posterSize(w, h)
                    val frame = if (Build.VERSION.SDK_INT >= 27) retriever.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, pw, ph) else retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    if (frame == null) return@runCatching null
                    try {
                        val (sw, sh) = MediaVideos.posterSize(frame.width, frame.height)
                        val scaled = if (sw == frame.width && sh == frame.height) frame else Bitmap.createScaledBitmap(frame, sw, sh, true)
                        try { ByteArrayOutputStream().use { scaled.compress(Bitmap.CompressFormat.JPEG, 80, it); it.toByteArray() } }
                        finally { if (scaled !== frame) scaled.recycle() }
                    } finally { frame.recycle() }
                } finally { runCatching { retriever.release() } }
            }.getOrNull()
            probing.set(false)
            main.post {
                main.removeCallbacks(timeout)
                if (!answered) { answered = true; if (attached) result.success(bytes) }
            }
        }
    }
}

internal object MediaVideos {
    fun localFile(path: String?): Boolean = path != null && File(path).isAbsolute && File(path).isFile
    fun seek(position: Long, duration: Long): Long = position.coerceIn(0L, maxOf(0L, duration))
    fun speed(value: Double?): Float = (value ?: 1.0).let { if (it.isFinite()) it else 1.0 }.coerceIn(0.25, 4.0).toFloat()
    fun rotation(degrees: Int): Int = when (val d = ((degrees % 360) + 360) % 360) { 90, 180, 270 -> d; else -> 0 }
    fun displaySize(width: Int, height: Int, rotationDegrees: Int, pixelRatio: Float): Pair<Int, Int> {
        val w = if (pixelRatio > 0f && pixelRatio.isFinite()) maxOf(1, (width * pixelRatio).roundToInt()) else width
        return if (rotation(rotationDegrees) % 180 == 0) w to height else height to w
    }
    fun posterSize(width: Int, height: Int): Pair<Int, Int> {
        val scale = minOf(1.0, 512.0 / maxOf(1, width, height))
        return maxOf(1, (width * scale).toInt()) to maxOf(1, (height * scale).toInt())
    }
}
