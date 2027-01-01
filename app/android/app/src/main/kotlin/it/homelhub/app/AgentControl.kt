package it.homelhub.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.Settings
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** What the app asks for to manage the agent of this phone: see local_agent.dart. */
class AgentControl(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "state" -> result.success(mapOf(
                    "on" to AgentService.isOn(activity), "auto" to AgentService.isAuto(activity),
                    "files" to files(), "battery" to battery(), "notices" to notices(),
                    "listener" to listener(),
                    "name" to (Settings.Global.getString(activity.contentResolver, "device_name") ?: Build.MODEL)))
                "start" -> { AgentService.start(activity); result.success(null) }
                "stop" -> { AgentService.stop(activity); result.success(null) }
                "auto" -> { AgentService.setAuto(activity, call.arguments as Boolean); result.success(null) }
                "manage" -> manage(call.arguments as String, result)
                "ask" -> { ask(call.arguments as String); result.success(null) }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("agent", e.message ?: e.toString(), null)
        }
    }

    /** The commands on modules, with the same code as the PCs. The first one starts Python: outside the thread of the interface. */
    private fun manage(args: String, result: MethodChannel.Result) {
        val app = activity.applicationContext
        commands.execute {
            val answer = runCatching {
                val folder = AgentService.folder(app).apply { mkdirs() }.absolutePath
                if (!Python.isStarted()) Python.start(AndroidPlatform(app))
                Python.getInstance().getModule("homelhub_agent.embedded").callAttr("manage", folder, args).toString()
            }
            activity.runOnUiThread {
                answer.fold({ result.success(it) }, { result.error("agent", it.message?.substringAfter("RuntimeError: ") ?: "$it", null) })
            }
        }
    }

    companion object { private val commands = Executors.newSingleThreadExecutor() }

    private fun has(p: String) = activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun files() =
        if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
        else has(Manifest.permission.WRITE_EXTERNAL_STORAGE)

    private fun battery() = activity.getSystemService(PowerManager::class.java)
        .isIgnoringBatteryOptimizations(activity.packageName)

    private fun notices() = Build.VERSION.SDK_INT < 33 || has(Manifest.permission.POST_NOTIFICATIONS)

    private fun listener() = Settings.Secure
        .getString(activity.contentResolver, "enabled_notification_listeners")
        ?.split(":")?.any { it.startsWith("${activity.packageName}/") } ?: false

    private fun ask(what: String) {
        val app = Uri.parse("package:${activity.packageName}")
        when (what) {
            "files" ->
                if (Build.VERSION.SDK_INT >= 30)
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, app))
                else activity.requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE), 21)
            "battery" -> activity.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app))
            "notices" -> if (Build.VERSION.SDK_INT >= 33)
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 22)
            "listener" -> activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        }
    }
}
