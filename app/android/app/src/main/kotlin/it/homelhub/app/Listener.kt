package it.homelhub.app

import android.app.Notification
import android.content.ComponentName
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors

class Listener : NotificationListenerService() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val agent = Agent(this)
    private var connected = false

    private val tick = object : Runnable {
        override fun run() {
            if (!connected) return
            send()
            main.postDelayed(this, 30_000)
        }
    }
    private val soon = Runnable { send() }

    private var media: MediaBridge? = null

    override fun onListenerConnected() {
        connected = true
        main.removeCallbacks(tick)
        main.post(tick)
        media = media ?: MediaBridge(this, ComponentName(this, Listener::class.java), ::label)
        media?.start()
    }

    override fun onListenerDisconnected() {
        connected = false
        main.removeCallbacks(tick)
        media?.stop()
    }

    override fun onDestroy() {
        media?.stop()
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) = changed()
    override fun onNotificationRemoved(sbn: StatusBarNotification?) = changed()

    private fun changed() { main.removeCallbacks(soon); main.postDelayed(soon, 1000) }

    private fun label(pkg: String): String = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (e: Exception) { pkg }

    private fun send() {
        if (!connected) return
        val active = try { activeNotifications } catch (e: Exception) { return } ?: return
        val items = JSONArray()
        active.filter { !it.isOngoing && it.notification.flags and Notification.FLAG_GROUP_SUMMARY == 0 }
            .sortedByDescending { it.postTime }
            .take(50)
            .forEach {
                val x = it.notification.extras
                items.put(JSONObject()
                    .put("app", label(it.packageName))
                    .put("title", x.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.take(200) ?: "")
                    .put("text", x.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.take(500) ?: "")
                    .put("time", it.postTime))
            }
        val body = JSONObject().put("items", items)
        io.execute {
            val result = try {
                val reply = agent.request("/notifications", body) ?: return@execute
                "HTTP ${reply.code}"
            } catch (e: Exception) { "errore: ${e.message}" }
            getSharedPreferences("cfg", MODE_PRIVATE).edit().putString("last", result).apply()
        }
    }
}
