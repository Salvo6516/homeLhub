package it.homelhub.app

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/** Accetta solo il certificato con l'impronta salvata nell'app: come connection.dart. */
private class Pinned(private val fingerprint: String) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        val found = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded)
            .joinToString("") { "%02x".format(it) }
        if (found != fingerprint) throw CertificateException("Impronta diversa da quella salvata")
    }
    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) =
        throw CertificateException()
    override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
}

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
        val scheme = if (prefs.getBoolean("secure", false)) "https" else "http"
        val address = if (':' in host) "[$host]" else host
        val c = URL("$scheme://$address:$port$path").openConnection() as HttpURLConnection
        val fingerprint = prefs.getString("fingerprint", null)
        if (c is HttpsURLConnection && fingerprint != null) {
            c.sslSocketFactory = SSLContext.getInstance("TLS")
                .apply { init(null, arrayOf(Pinned(fingerprint)), null) }.socketFactory
            c.setHostnameVerifier { _, _ -> true }     // lo identifica l'impronta, non il nome
        }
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
