package it.homelhub.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.Process
import androidx.annotation.Keep
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import java.io.File

/**
 * The agent of this phone: Python in a foreground service, in a process of its own (":agent").
 * Stopping it closes the process, so every start is clean and reads the configuration again.
 */
class AgentService : Service() {
    private var started = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        foreground()
        if (intent?.action == STOP) { quit(); return START_NOT_STICKY }
        if (!started) {
            started = true
            stayAwake()
            val folder = folder(this).apply { mkdirs() }.absolutePath
            if (!Python.isStarted()) Python.start(AndroidPlatform(this))
            Thread({ Python.getInstance().getModule("homelhub_agent.embedded").callAttr("run", folder, this) },
                "agent").start()
        }
        return START_STICKY
    }

    /** Called by embedded.py when the agent cannot start: trying again right away would not help. */
    @Keep
    fun failed(reason: String) {
        manager().notify(2, builder(getString(R.string.agent_failed), reason).setAutoCancel(true).build())
        quit()
    }

    private fun quit() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        Process.killProcess(Process.myPid())
    }

    private fun manager() = getSystemService(NotificationManager::class.java)

    private fun builder(title: String, text: String?): Notification.Builder {
        manager().createNotificationChannel(
            NotificationChannel("agent", getString(R.string.agent_channel), NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, "agent")
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(title).setContentText(text).setContentIntent(open)
    }

    private fun foreground() {
        val n = builder(getString(R.string.agent_shared), getString(R.string.agent_tap)).setOngoing(true).build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(1, n)
    }

    /** With the screen off the phone would stop answering. They are released when the process ends. */
    @Suppress("DEPRECATION")
    private fun stayAwake() {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "homelhub:agent").acquire()
        (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "homelhub:agent").acquire()
    }

    companion object {
        const val STOP = "stop"
        fun folder(c: Context) = File(c.filesDir, "agent")
        private fun prefs(c: Context) = c.getSharedPreferences("agent", Context.MODE_PRIVATE)

        fun isOn(c: Context) = prefs(c).getBoolean("on", false)
        fun isAuto(c: Context) = prefs(c).getBoolean("auto", true)
        fun setAuto(c: Context, v: Boolean) = prefs(c).edit().putBoolean("auto", v).apply()

        fun start(c: Context) {
            prefs(c).edit().putBoolean("on", true).apply()
            c.startForegroundService(Intent(c, AgentService::class.java))
        }

        fun stop(c: Context) {
            prefs(c).edit().putBoolean("on", false).apply()
            c.startForegroundService(Intent(c, AgentService::class.java).setAction(STOP))
        }
    }
}

/** After the phone is turned on or the app is updated. */
class AgentBoot : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (AgentService.isOn(context) && AgentService.isAuto(context)) AgentService.start(context)
    }
}
