package it.homelhub.app

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/** Richieste all'agent di questo telefono, scelto nell'app ("questo telefono"). */
class Agent(private val context: Context) {
    class Reply(val code: Int, val body: String)

    /** null se nessun dispositivo e' stato scelto. Lancia un'eccezione se la rete non va. */
    fun request(path: String, body: JSONObject? = null, readTimeoutMs: Int = 4000): Reply? {
        val prefs = context.getSharedPreferences("cfg", Context.MODE_PRIVATE)
        val host = prefs.getString("host", "") ?: ""
        val token = prefs.getString("token", "") ?: ""
        val port = prefs.getInt("port", 8000)
        if (host.isEmpty() || token.isEmpty()) return null
        val c = URL("http://$host:$port$path").openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 4000
            c.readTimeout = readTimeoutMs
            c.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                val bytes = body.toString().toByteArray()
                c.requestMethod = "POST"
                c.doOutput = true
                c.setFixedLengthStreamingMode(bytes.size)
                c.outputStream.use { it.write(bytes) }
            }
            val code = c.responseCode
            val text = if (code == 200) c.inputStream.bufferedReader().use { it.readText() } else ""
            return Reply(code, text)
        } finally {
            c.disconnect()
        }
    }
}
