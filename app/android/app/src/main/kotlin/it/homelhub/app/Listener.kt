package it.homelhub.app

import android.app.Notification
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import androidx.core.content.ContextCompat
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

    /** Da androidos.py, che gira in un altro processo di questa app: nessun altro puo' mandarlo. */
    private val dismissals = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val ids = JSONArray(intent.getStringExtra("ids") ?: return)
            dismiss((0 until ids.length()).map { ids.getString(it) }.toSet())
        }
    }
    private var listening = false

    override fun onListenerConnected() {
        connected = true
        if (!listening) {
            ContextCompat.registerReceiver(this, dismissals, IntentFilter("it.homelhub.app.DISMISS"),
                ContextCompat.RECEIVER_NOT_EXPORTED)
            listening = true
        }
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
        if (listening) unregisterReceiver(dismissals)
        listening = false
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) = changed()
    override fun onNotificationRemoved(sbn: StatusBarNotification?) = changed()

    private fun changed() { main.removeCallbacks(soon); main.postDelayed(soon, 1000) }

    private fun label(pkg: String): String = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (e: Exception) { pkg }

    /** Con l'ora: se nel frattempo e' stata aggiornata con un messaggio nuovo, resta. */
    private fun id(sbn: StatusBarNotification) = "${sbn.key}|${sbn.postTime}"

    private fun summary(sbn: StatusBarNotification) = sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0

    private fun dismiss(ids: Set<String>) {
        val all = try { activeNotifications } catch (e: Exception) { return } ?: return
        val (gone, left) = all.partition { !summary(it) && it.isClearable && id(it) in ids }
        gone.forEach { cancelNotification(it.key) }
        // L'intestazione di un gruppo rimasto vuoto: nell'elenco non si vede, sul telefono si'.
        left.filter { s -> summary(s) && s.isClearable && gone.any { it.groupKey == s.groupKey } &&
                left.none { !summary(it) && it.groupKey == s.groupKey } }
            .forEach { cancelNotification(it.key) }
    }

    private fun send() {
        if (!connected) return
        val active = try { activeNotifications } catch (e: Exception) { return } ?: return
        val items = JSONArray()
        active.filter { !it.isOngoing && !summary(it) }
            .sortedByDescending { it.postTime }
            .take(50)
            .forEach {
                val x = it.notification.extras
                items.put(JSONObject()
                    .put("id", if (it.isClearable) id(it) else null)
                    .put("app", label(it.packageName))
                    .put("title", x.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.take(200) ?: "")
                    .put("text", x.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.take(500) ?: "")
                    .put("time", it.postTime))
            }
        val body = JSONObject().put("items", items)
        io.execute {
            try { agent.request("/m/notifications/list", body) } catch (e: Exception) { /* riprova al prossimo invio */ }
        }
    }
}
