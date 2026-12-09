// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Geplante Nachrichten (wie ScheduledMessageReceiver/RescheduleAlarmsReceiver
 * des Forks): genauer Wecker je Nachricht, nach Neustart, Update und
 * Zeitumstellung neu gestellt. Anhaenge liegen bis zum Senden im App-Ordner.
 */
object SmsGeplant {
    private fun ordner(c: Context) = File(c.filesDir, "geplant").apply { mkdirs() }

    fun alle(c: Context): JSONArray = SmsZusatz.liste(c, SmsZusatz.GEPLANT)

    /** [n]: id, threadId, adressen, text, zeit (ms), sim, anhaenge [{bytes, typ, name}] */
    @Synchronized
    fun planen(c: Context, n: Map<String, Any?>): Long {
        val id = (n["id"] as? Number)?.toLong() ?: System.currentTimeMillis()
        loeschen(c, id, dateienWeg = false)
        val anh = JSONArray()
        @Suppress("UNCHECKED_CAST")
        (n["anhaenge"] as? List<Map<String, Any?>>)?.forEachIndexed { i, a ->
            val bytes = a["bytes"] as? ByteArray
            val pfad = if (bytes != null) {
                File(ordner(c), "${id}_$i").apply { writeBytes(bytes) }.absolutePath
            } else {
                a["pfad"] as? String
            }
            if (pfad != null) anh.put(JSONObject().put("pfad", pfad).put("typ", a["typ"]).put("name", a["name"]))
        }
        val o = JSONObject()
            .put("id", id)
            .put("threadId", (n["threadId"] as? Number)?.toLong() ?: 0L)
            .put("adressen", JSONArray((n["adressen"] as? List<*>)?.map { it.toString() } ?: emptyList<String>()))
            .put("text", n["text"] as? String ?: "")
            .put("zeit", (n["zeit"] as Number).toLong())
            .put("sim", (n["sim"] as? Number)?.toInt() ?: -1)
            .put("anhaenge", anh)
        val l = alle(c).put(o)
        SmsZusatz.setzen(c, SmsZusatz.GEPLANT, l.toString())
        wecker(c, o)
        return id
    }

    @Synchronized
    fun loeschen(c: Context, id: Long, dateienWeg: Boolean = true) {
        val l = alle(c)
        val neu = JSONArray()
        for (i in 0 until l.length()) {
            val o = l.optJSONObject(i) ?: continue
            if (o.optLong("id") == id) {
                if (dateienWeg) {
                    val a = o.optJSONArray("anhaenge") ?: JSONArray()
                    for (j in 0 until a.length()) File(a.optJSONObject(j)?.optString("pfad") ?: "").delete()
                }
            } else {
                neu.put(o)
            }
        }
        SmsZusatz.setzen(c, SmsZusatz.GEPLANT, neu.toString())
        c.getSystemService(AlarmManager::class.java)?.cancel(pi(c, id))
    }

    private fun pi(c: Context, id: Long): PendingIntent = PendingIntent.getBroadcast(
        c, (id % Int.MAX_VALUE).toInt(),
        Intent(c, GeplantWecker::class.java).putExtra("id", id),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun wecker(c: Context, o: JSONObject) {
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        val zeit = o.optLong("zeit")
        val p = pi(c, o.optLong("id"))
        try {
            if (Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()) {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, zeit, p)
            } else {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, zeit, p)
            }
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, zeit, p)
        }
    }

    fun alleNeuStellen(c: Context) {
        val l = alle(c)
        for (i in 0 until l.length()) l.optJSONObject(i)?.let { wecker(c, it) }
    }

    /** Jetzt senden (Wecker oder "Jetzt senden" in der App). */
    fun senden(c: Context, id: Long) {
        val l = alle(c)
        var o: JSONObject? = null
        for (i in 0 until l.length()) if (l.optJSONObject(i)?.optLong("id") == id) o = l.optJSONObject(i)
        o ?: return
        val adressen = o.optJSONArray("adressen")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList()
        val anh = ArrayList<Anhang>()
        o.optJSONArray("anhaenge")?.let { a ->
            for (j in 0 until a.length()) {
                val x = a.optJSONObject(j) ?: continue
                val f = File(x.optString("pfad"))
                if (f.exists()) anh.add(Anhang(f.readBytes(), x.optString("typ"), x.optString("name")))
            }
        }
        val sim = o.optInt("sim", -1)
        try {
            SmsSenden.sendenJetzt(c, adressen, o.optString("text"), if (sim >= 0) sim else null, anh)
        } catch (e: Exception) {
            SmsKanal.melden(mapOf("art" to "fehler", "text" to "Geplante Nachricht: ${e.message}"))
        }
        loeschen(c, id)
        SmsKanal.melden(mapOf("art" to "geaendert"))
    }
}

class GeplantWecker : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getLongExtra("id", 0L)
        val p = goAsync()
        Thread {
            try {
                SmsGeplant.senden(context.applicationContext, id)
            } finally {
                p.finish()
            }
        }.start()
    }
}

class GeplantNeuStellen : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SmsGeplant.alleNeuStellen(context.applicationContext)
    }
}
