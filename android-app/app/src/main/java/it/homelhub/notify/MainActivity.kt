package it.homelhub.notify

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.text.InputType
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

class MainActivity : Activity() {
    private lateinit var status: TextView

    private fun show() {
        val last = getSharedPreferences("cfg", MODE_PRIVATE).getString("last", "nessun invio")
        status.text = "Ultimo invio: $last"
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val prefs = getSharedPreferences("cfg", MODE_PRIVATE)
        val host = EditText(this).apply {
            hint = "IP Tailscale di questo telefono"
            setText(prefs.getString("host", ""))
        }
        val token = EditText(this).apply {
            hint = "Token dell'agent di questo telefono"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            setText(prefs.getString("token", ""))
        }
        status = TextView(this)
        fun button(label: String, action: () -> Unit) =
            Button(this).apply { text = label; setOnClickListener { action() } }

        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 48, 48, 48)
            addView(host)
            addView(token)
            addView(button("Salva") {
                prefs.edit().putString("host", host.text.toString().trim())
                    .putString("token", token.text.toString().trim()).apply()
            })
            addView(button("Accesso alle notifiche") {
                startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            })
            addView(button("Aggiorna stato") { show() })
            addView(status)
        })
        show()
    }
}
