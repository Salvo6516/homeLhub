package it.homelhub.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Scelta dei file da caricare e salvataggio in Download, sempre a blocchi. */
class Files(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(result)
            "save" -> background(result) {
                save(File(call.argument<String>("path")!!), call.argument<String>("name")!!)
            }
            "open" -> open(Uri.parse(call.arguments as String), result)
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any) = io.execute {
        try {
            val value = work()
            activity.runOnUiThread { result.success(value) }
        } catch (e: Exception) {
            activity.runOnUiThread { result.error("file", e.message ?: e.toString(), null) }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (pending != null) return result.error("file", "Selezione gia' aperta", null)
        pending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, PICK)
        } catch (e: Exception) {
            pending = null
            result.error("file", "Nessun selettore di file disponibile", null)
        }
    }

    fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK) return false
        val result = pending ?: return true
        pending = null
        val uris = mutableListOf<Uri>()
        if (resultCode == Activity.RESULT_OK) {
            val clip = data?.clipData
            if (clip != null) for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
            else data?.data?.let { uris.add(it) }
        }
        background(result) { uris.map { copyToCache(it) } }
        return true
    }

    private fun copyToCache(uri: Uri): Map<String, String> {
        val resolver = activity.contentResolver
        val shown = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        val name = (shown ?: "file").replace('/', '_').replace('\\', '_')
        val dir = File(activity.cacheDir, "upload/${UUID.randomUUID()}").apply { mkdirs() }
        val copy = File(dir, "dati")
        try {
            resolver.openInputStream(uri)!!.use { i -> copy.outputStream().use { o -> i.copyTo(o) } }
        } catch (e: Exception) {
            dir.deleteRecursively()
            throw e
        }
        return mapOf("path" to copy.path, "name" to name)
    }

    private fun open(uri: Uri, result: MethodChannel.Result) = try {
        val type = activity.contentResolver.getType(uri)
            ?: throw IllegalStateException("Il file scaricato non c'è più")
        activity.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, type)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        result.success(null)
    } catch (e: ActivityNotFoundException) {
        result.error("file", "Nessuna app può aprire questo tipo di file", null)
    } catch (e: Exception) {
        result.error("file", e.message ?: e.toString(), null)
    }

    private fun save(source: File, name: String): Map<String, String> {
        val resolver = activity.contentResolver
        val uri = resolver.insert(
            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }) ?: throw IllegalStateException("Cartella Download non disponibile")
        try {
            resolver.openOutputStream(uri)!!.use { o -> source.inputStream().use { i -> i.copyTo(o) } }
            resolver.update(
                uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        val saved = resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: name
        return mapOf("name" to saved, "uri" to uri.toString())
    }

    private companion object { const val PICK = 4201 }
}
