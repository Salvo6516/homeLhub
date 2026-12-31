package it.homelhub.app

import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var files: Files

    @Deprecated("FlutterActivity non e' una ComponentActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!files.onResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        files = Files(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "it.homelhub/files")
            .setMethodCallHandler(files)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "it.homelhub/agent")
            .setMethodCallHandler(AgentControl(this))
        val prefs = getSharedPreferences("cfg", MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "it.homelhub/notifications")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> {
                        val enabled = Settings.Secure
                            .getString(contentResolver, "enabled_notification_listeners")
                            ?.split(":")?.any { it.startsWith("$packageName/") } ?: false
                        result.success(mapOf(
                            "id" to prefs.getString("id", ""),
                            "enabled" to enabled,
                            "last" to prefs.getString("last", null)))
                    }
                    "configure" -> {
                        prefs.edit()
                            .putString("id", call.argument<String>("id"))
                            .putString("host", call.argument<String>("host"))
                            .putInt("port", call.argument<Int>("port") ?: 8000)
                            .putString("token", call.argument<String>("token"))
                            .putBoolean("secure", call.argument<Boolean>("secure") ?: false)
                            .putString("fingerprint", call.argument<String>("fingerprint"))
                            .remove("last").apply()
                        result.success(null)
                    }
                    "clear" -> { prefs.edit().clear().apply(); result.success(null) }
                    "openSettings" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
