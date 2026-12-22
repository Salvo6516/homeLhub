package it.homelhub.app

import android.app.Notification
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

class Listener : NotificationListenerService() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var connected = false

    private val tick = object : Runnable {
        override fun run() {
            if (!connected) return
            send()
            main.postDelayed(this, 30_000)
        }
    }
    private val soon = Runnable { send() }

    override fun onListenerConnected() { connected = true; main.removeCallbacks(tick); main.post(tick) }
    override fun onListenerDisconnected() { connected = false; main.removeCallbacks(tick) }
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
        val prefs = getSharedPreferences("cfg", MODE_PRIVATE)
        val host = prefs.getString("host", "") ?: ""
        val token = prefs.getString("token", "") ?: ""
        val port = prefs.getInt("port", 8000)
        if (host.isEmpty() || token.isEmpty()) return
        val body = JSONObject().put("items", items).toString().toByteArray()
        io.execute {
            val result = try {
                val c = URL("http://$host:$port/notifications").openConnection() as HttpURLConnection
                c.requestMethod = "POST"
                c.connectTimeout = 4000
                c.readTimeout = 4000
                c.doOutput = true
                c.setRequestProperty("Authorization", "Bearer $token")
                c.setFixedLengthStreamingMode(body.size)
                c.outputStream.use { o -> o.write(body) }
                "HTTP ${c.responseCode}".also { c.disconnect() }
            } catch (e: Exception) { "errore: ${e.message}" }
            prefs.edit().putString("last", result).apply()
        }
    }
}
