// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import java.lang.ref.WeakReference

/**
 * Rotes Vollbild beim Notfall, auch ueber dem Sperrbildschirm (wie im Fork).
 * „Verstanden“ stellt Sirene und Wiederholung ab und schickt die Lesebestaetigung
 * ([NotfallAlarm.verstanden]). Zurueck schliesst es nicht.
 */
class NotfallActivity : Activity() {

    companion object {
        private var offen = WeakReference<NotfallActivity>(null)

        /** Entwarnung, Bestaetigung auf einem anderen Weg */
        fun schliesseAlle() {
            offen.get()?.let { a -> a.runOnUiThread { a.finish() } }
        }

        /** neuer Text (Nachricht geholt, zweite Ausloesung) */
        fun aktualisieren() {
            offen.get()?.let { a -> a.runOnUiThread { a.zeigen() } }
        }
    }

    private lateinit var wer: TextView
    private lateinit var text: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        offen = WeakReference(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.setDecorFitsSystemWindows(window, false)

        val dp = resources.displayMetrics.density
        fun tv(sp: Float, fett: Boolean = false) = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
            gravity = Gravity.CENTER
            if (fett) typeface = Typeface.DEFAULT_BOLD
            setPadding(0, (8 * dp).toInt(), 0, (8 * dp).toInt())
        }
        wer = tv(18f)
        text = tv(26f, true)
        val rand = (24 * dp).toInt()
        val inhalt = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(0xFFB91C1C.toInt())
            addView(tv(40f, true).apply { this.text = "🚨 NOTFALL" })
            addView(wer)
            addView(text)
            addView(Button(this@NotfallActivity).apply {
                this.text = "Verstanden"
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
                setOnClickListener {
                    NotfallAlarm.verstanden(this@NotfallActivity)
                    finish()
                }
            }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                topMargin = (32 * dp).toInt()
            })
        }
        // Rot bis unter die Leisten, Text und Knopf nicht unter Kamerausschnitt oder Gestenleiste
        ViewCompat.setOnApplyWindowInsetsListener(inhalt) { v, i ->
            val r = i.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            v.setPadding(rand + r.left, 2 * rand + r.top, rand + r.right, 2 * rand + r.bottom)
            WindowInsetsCompat.CONSUMED
        }
        setContentView(inhalt)
        WindowCompat.getInsetsController(window, inhalt).isAppearanceLightStatusBars = false
        zeigen()
    }

    fun zeigen() {
        val o = NotfallAlarm.offen(this)
        if (o == null) {
            finish()
            return
        }
        wer.text = listOf(o.titel, o.absender).filter { it.isNotBlank() }.distinct().joinToString(" · ")
        text.text = o.text.ifBlank { NotfallAlarm.TEXT_OHNE }
    }

    @Deprecated("Zurueck schliesst den Alarm nicht; nur „Verstanden“")
    override fun onBackPressed() {
        // absichtlich leer
    }

    override fun onDestroy() {
        if (offen.get() === this) offen = WeakReference(null)
        super.onDestroy()
    }
}
