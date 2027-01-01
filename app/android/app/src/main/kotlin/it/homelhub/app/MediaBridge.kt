package it.homelhub.app

import android.content.ComponentName
import android.content.Context
import android.content.pm.ApplicationInfo
import android.database.ContentObserver
import android.graphics.Bitmap
import android.util.Base64
import java.io.ByteArrayOutputStream
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import kotlin.math.roundToInt

/**
 * Tells the agent what is playing and carries out its commands. It lives inside the service of the
 * notifications: that is the permission that lets us see the players of the other apps.
 */
class MediaBridge(
    private val context: Context,
    private val component: ComponentName,
    private val label: (String) -> String,
) {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val agent = Agent(context)
    private val manager = context.getSystemService(MediaSessionManager::class.java)
    private val audio = context.getSystemService(AudioManager::class.java)
    private var controllers = listOf<MediaController>()
    @Volatile private var poller: Thread? = null
    private var running = false

    private val callback = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) = changed()
        override fun onMetadataChanged(metadata: MediaMetadata?) = changed()
        override fun onSessionDestroyed() = changed()
    }
    private val sessionsChanged =
        MediaSessionManager.OnActiveSessionsChangedListener { list -> watch(list ?: emptyList()) }
    private val volumeChanged = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) = changed()
    }
    private val report = Runnable { send(null, true) }
    private val heartbeat = object : Runnable {
        override fun run() {
            send(null, true)
            main.postDelayed(this, 30_000)
        }
    }

    fun start() {
        if (running) return
        running = true
        manager.addOnActiveSessionsChangedListener(sessionsChanged, component, main)
        context.contentResolver.registerContentObserver(Settings.System.CONTENT_URI, true, volumeChanged)
        watch(manager.getActiveSessions(component))
        main.post(heartbeat)
        thread(start = false, name = "media-commands") { poll() }.also { poller = it }.start()
    }

    fun stop() {
        if (!running) return
        running = false
        poller?.interrupt()
        poller = null
        manager.removeOnActiveSessionsChangedListener(sessionsChanged)
        context.contentResolver.unregisterContentObserver(volumeChanged)
        controllers.forEach { it.unregisterCallback(callback) }
        controllers = emptyList()
        main.removeCallbacks(report)
        main.removeCallbacks(heartbeat)
    }

    private fun watch(list: List<MediaController>) {
        controllers.forEach { it.unregisterCallback(callback) }
        controllers = list
        controllers.forEach { it.registerCallback(callback, main) }
        changed()
    }

    // A change of track causes several notices together: one is enough.
    private fun changed() {
        main.removeCallbacks(report)
        if (running) main.postDelayed(report, 200)
    }

    /** Whoever is playing, otherwise the most recent (Android already sorts the list). */
    private fun current(): MediaController? =
        controllers.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
            ?: controllers.firstOrNull { it.playbackState != null }

    private fun allows(state: PlaybackState?, vararg actions: Long): Boolean =
        state != null && actions.any { state.actions and it != 0L }

    private fun volumePercent(): Int {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return (audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100f / max).roundToInt()
    }

    /** Cover reduced to 384 px, as JPEG. */
    private fun cover(meta: MediaMetadata?): String? {
        val source = listOf(MediaMetadata.METADATA_KEY_ALBUM_ART, MediaMetadata.METADATA_KEY_ART,
            MediaMetadata.METADATA_KEY_DISPLAY_ICON).firstNotNullOfOrNull { meta?.getBitmap(it) } ?: return null
        val scale = minOf(1f, 384f / maxOf(source.width, source.height))
        val small = Bitmap.createScaledBitmap(source, maxOf(1, (source.width * scale).toInt()),
            maxOf(1, (source.height * scale).toInt()), true)
        val out = ByteArrayOutputStream()
        small.compress(Bitmap.CompressFormat.JPEG, 80, out)
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    /** Music or video: the app says so with its category or its audio. Null if it cannot be told. */
    private fun kind(c: MediaController, album: String?): String? {
        val category = try {
            context.packageManager.getApplicationInfo(c.packageName, 0).category
        } catch (_: Exception) {
            ApplicationInfo.CATEGORY_UNDEFINED
        }
        if (category == ApplicationInfo.CATEGORY_VIDEO) return "video"
        if (category == ApplicationInfo.CATEGORY_AUDIO) return "music"
        if (c.playbackInfo?.audioAttributes?.contentType == AudioAttributes.CONTENT_TYPE_MOVIE) return "video"
        if (album != null) return "music"
        return if (BROWSERS.any { c.packageName.contains(it) }) "video" else null
    }

    private fun describe(): JSONObject {
        val c = current()
        val state = c?.playbackState
        val meta = c?.metadata
        fun text(vararg keys: String): String? =
            keys.firstNotNullOfOrNull { k -> meta?.getText(k)?.toString()?.takeIf { it.isNotBlank() } }
        val album = text(MediaMetadata.METADATA_KEY_ALBUM)
        val playing = state?.state == PlaybackState.STATE_PLAYING
        var position: Double? = null
        if (state != null && state.position >= 0) {
            val since = if (playing) SystemClock.elapsedRealtime() - state.lastPositionUpdateTime else 0L
            position = (state.position + since * state.playbackSpeed) / 1000.0
        }
        val length = meta?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L
        val fixed = audio.isVolumeFixed
        return JSONObject()
            .put("available", c != null)
            .put("player", c?.let { label(it.packageName) })
            .put("state", when (state?.state) {
                null -> "none"
                PlaybackState.STATE_PLAYING, PlaybackState.STATE_BUFFERING -> "playing"
                PlaybackState.STATE_PAUSED -> "paused"
                else -> "stopped"
            })
            .put("kind", c?.let { kind(it, album) })
            .put("title", text(MediaMetadata.METADATA_KEY_TITLE, MediaMetadata.METADATA_KEY_DISPLAY_TITLE))
            .put("artist", text(MediaMetadata.METADATA_KEY_ARTIST, MediaMetadata.METADATA_KEY_ALBUM_ARTIST,
                MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE))
            .put("album", album)
            .put("art", cover(meta))
            .put("position_s", position)
            .put("length_s", if (length > 0) length / 1000.0 else null)
            .put("speed", if (state != null && state.playbackSpeed > 0) state.playbackSpeed.toDouble() else 1.0)
            .put("volume_percent", volumePercent())
            .put("muted", audio.isStreamMute(AudioManager.STREAM_MUSIC))
            .put("can", JSONObject()
                .put("play_pause", allows(state, PlaybackState.ACTION_PLAY, PlaybackState.ACTION_PAUSE,
                    PlaybackState.ACTION_PLAY_PAUSE))
                .put("next", allows(state, PlaybackState.ACTION_SKIP_TO_NEXT))
                .put("previous", allows(state, PlaybackState.ACTION_SKIP_TO_PREVIOUS))
                .put("volume", !fixed)
                .put("mute", !fixed)
                .put("seek", allows(state, PlaybackState.ACTION_SEEK_TO)))
    }

    private fun send(ack: Int?, ok: Boolean) {
        val body = describe()
        if (ack != null) body.put("ack", ack).put("ok", ok)
        io.execute {
            try { agent.request("/m/media/session", body) } catch (e: Exception) { /* tries again at the next sending */ }
        }
    }

    private fun execute(action: String, value: Int): Boolean {
        val music = AudioManager.STREAM_MUSIC
        when (action) {
            "volume" -> audio.setStreamVolume(
                music, (value / 100f * audio.getStreamMaxVolume(music)).roundToInt(), 0)
            "mute" -> audio.adjustStreamVolume(music, AudioManager.ADJUST_TOGGLE_MUTE, 0)
            else -> {
                val c = current() ?: return false
                val playing = c.playbackState?.state == PlaybackState.STATE_PLAYING
                when (action) {
                    "play" -> c.transportControls.play()
                    "pause" -> c.transportControls.pause()
                    "toggle" -> if (playing) c.transportControls.pause() else c.transportControls.play()
                    "next" -> c.transportControls.skipToNext()
                    "previous" -> c.transportControls.skipToPrevious()
                    "seek" -> c.transportControls.seekTo(value * 1000L)
                    else -> return false
                }
            }
        }
        return true
    }

    private fun run(command: JSONObject) {
        if (!running) return
        // setStreamVolume can be forbidden in "Do not disturb".
        val ok = try {
            execute(command.getString("action"), command.optInt("value"))
        } catch (e: RuntimeException) { false }
        // The player changes state a moment after the command: the outcome waits for the new state.
        main.postDelayed({ if (running) send(command.getInt("id"), ok) }, 250)
    }

    /** A request always open: the agent answers as soon as a command arrives. */
    private fun poll() {
        var pause = 5_000L
        while (poller === Thread.currentThread()) {
            try {
                val reply = agent.request("/m/media/commands?wait=25", readTimeoutMs = 35_000)
                if (reply?.code == 200) {
                    pause = 5_000L
                    if (poller !== Thread.currentThread()) return
                    val list = JSONObject(reply.body).getJSONArray("commands")
                    for (i in 0 until list.length()) {
                        val command = list.getJSONObject(i)
                        main.post { run(command) }
                    }
                    continue
                }
            } catch (e: InterruptedException) {
                return
            } catch (e: Exception) { /* agent off or no network */ }
            try { Thread.sleep(pause) } catch (e: InterruptedException) { return }
            pause = minOf(pause * 2, 60_000L)
        }
    }

    private companion object {
        val BROWSERS = listOf("chrom", "firefox", "fenix", "brave", "opera", "vivaldi", "emmx", "sbrowser", "duckduckgo")
    }
}
