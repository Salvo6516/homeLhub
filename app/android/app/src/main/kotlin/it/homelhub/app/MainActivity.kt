package it.homelhub.app

import android.content.Intent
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
                    "target" -> result.success(prefs.getString("id", ""))
                    "configure" -> {
                        prefs.edit()
                            .putString("id", call.argument<String>("id"))
                            .putString("host", call.argument<String>("host"))
                            .putInt("port", call.argument<Int>("port") ?: 8000)
                            .putString("token", call.argument<String>("token"))
                            .putBoolean("secure", call.argument<Boolean>("secure") ?: false)
                            .putString("fingerprint", call.argument<String>("fingerprint")).apply()
                        result.success(null)
                    }
                    "clear" -> { prefs.edit().clear().apply(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
    }
}
