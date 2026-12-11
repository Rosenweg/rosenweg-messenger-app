// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import ch.rosenweg4303.messenger.R
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.sin

/**
 * Notfall-Alarm in Kotlin (aus messages-rosenweg RosenwegNotfall.kt uebernommen):
 * rotes Vollbild ueber dem Sperrbildschirm, Sirene 600-1200 Hz mit Alarm-Lautstaerke,
 * Vibration, Bildschirm wecken, Wiederholung alle 2 min (hoechstens 60 min) ueber den
 * AlarmManager - auch ohne laufende Flutter-Oberflaeche. Ausgeloest wird er
 *
 *  - aus FCM direkt in Kotlin ([NotfallFcm], kein Dart noetig),
 *  - aus Dart (offene App oder Vordergrund-Dienst mit eigener MQTT-Verbindung), [NotfallKanal].
 *
 * Doppelte Ausloesungen (FCM kennt nur die Server-ID, MQTT nur die clientMsgId) fasst
 * [ausloesen] zusammen: ein offener Alarm im selben Gespraech nimmt neue Schluessel auf,
 * statt neu zu alarmieren; schon bekannte Schluessel (alarmiert, bestaetigt, entwarnt)
 * loesen nie wieder aus.
 *
 * "Verstanden" ([verstanden]) stellt alles ab und legt die Lesebestaetigung in die
 * Warteschlange; gesendet wird sie ueber Dart ([NotfallKanal.quittungenSenden]).
 */
object NotfallAlarm {
    private const val TAG = "RosenwegNotfall"
    const val KANAL = "rosenweg_notfall"
    const val MELDUNG_ID = 4304
    private const val PREFS = "messenger_notfall"
    const val NOTFALL_KANAL = "notfall"

    // je Alarm 30 s Sirene + Vibration, dann Ruhe bis zur Wiederholung
    const val SIRENE_MAX_MS = 30_000L
    private const val WIEDERHOLEN_MS = 2 * 60_000L
    private const val HOECHSTENS_MS = 60 * 60_000L

    // zweite Ausloesung desselben Gespraechs innert dieser Zeit: kein neuer Alarm (FCM + MQTT)
    private const val ZUSAMMEN_MS = 60_000L
    private const val BEKANNT_MS = 24 * 60 * 60_000L

    // Entwarnung, die vor dem Alarm geschickt wurde (spaet zugestellt), gilt nicht; Spiel fuer Uhren
    private const val UHR_SPIEL_MS = 120_000L
    private const val UHR_SPIEL_FCM_MS = 15_000L
    const val AKTION_WIEDERHOLEN = "ch.rosenweg4303.messenger.NOTFALL_WIEDERHOLEN"

    data class Ausloeser(
        val convId: String,
        val clientMsgId: String?,
        val serverId: Long?,
        val titel: String,
        val absender: String,
        val text: String,
        /** Zeitpunkt der Nachricht bzw. des Versands (ms), 0 = unbekannt */
        val zeit: Long,
        /** FCM-Erinnerung des Servers: nie neu alarmieren, wenn der Alarm schon offen ist */
        val erinnerung: Boolean = false,
        /** aus FCM ([zeit] = Server-Uhr) statt aus Dart/MQTT ([zeit] = Uhr des Absenders) */
        val ausFcm: Boolean = false,
    ) {
        val schluessel: Set<String> get() = setOfNotNull(clientMsgId?.let { "c:$it" }, serverId?.let { "s:$it" })
    }

    data class Offen(
        val convId: String,
        val schluessel: Set<String>,
        val titel: String,
        val absender: String,
        val text: String,
        val start: Long,
        val letzter: Long,
        val ausloeserZeit: Long,
        val ausloeserFcm: Boolean,
    ) {
        val clientMsgId: String? get() = schluessel.firstOrNull { it.startsWith("c:") }?.substring(2)
        val serverId: Long? get() = schluessel.firstOrNull { it.startsWith("s:") }?.substring(2)?.toLongOrNull()
    }

    fun prefs(c: Context): SharedPreferences = c.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // ── Zustand ─────────────────────────────────────────────────────────

    fun offen(c: Context): Offen? {
        val p = prefs(c)
        val conv = p.getString("conv", null) ?: return null
        return Offen(
            conv, p.getStringSet("schluessel", emptySet())?.toSet() ?: emptySet(),
            p.getString("titel", "") ?: "", p.getString("absender", "") ?: "", p.getString("text", "") ?: "",
            p.getLong("start", 0), p.getLong("letzter", 0), p.getLong("ausloeser_zeit", 0),
            p.getBoolean("ausloeser_fcm", false),
        )
    }

    private fun merken(c: Context, o: Offen) {
        prefs(c).edit().putString("conv", o.convId).putStringSet("schluessel", o.schluessel)
            .putString("titel", o.titel).putString("absender", o.absender).putString("text", o.text)
            .putLong("start", o.start).putLong("letzter", o.letzter).putLong("ausloeser_zeit", o.ausloeserZeit)
            .putBoolean("ausloeser_fcm", o.ausloeserFcm).commit()
    }

    private fun vergessen(c: Context) {
        prefs(c).edit().remove("conv").remove("schluessel").remove("titel").remove("absender").remove("text")
            .remove("start").remove("letzter").remove("ausloeser_zeit").remove("ausloeser_fcm").commit()
        try {
            c.getSystemService(AlarmManager::class.java)?.cancel(wiederholAbsicht(c))
        } catch (_: Exception) {
        }
    }

    /** Schluessel, die nie mehr ausloesen (alarmiert, bestaetigt, entwarnt), mit Zeit; 24 h. */
    private fun bekannt(c: Context): MutableMap<String, Long> {
        val jetzt = System.currentTimeMillis()
        val m = mutableMapOf<String, Long>()
        for (e in prefs(c).getStringSet("bekannt", emptySet()) ?: emptySet()) {
            val i = e.lastIndexOf('|')
            if (i <= 0) continue
            val t = e.substring(i + 1).toLongOrNull() ?: continue
            if (jetzt - t < BEKANNT_MS) m[e.substring(0, i)] = t
        }
        return m
    }

    private fun bekanntMerken(c: Context, neu: Collection<String>) {
        if (neu.isEmpty()) return
        val m = bekannt(c)
        val jetzt = System.currentTimeMillis()
        neu.forEach { m[it] = jetzt }
        prefs(c).edit().putStringSet("bekannt", m.map { "${it.key}|${it.value}" }.toSet()).commit()
    }

    fun istBekannt(c: Context, convId: String, clientMsgId: String?, serverId: Long?): Boolean {
        val k = Ausloeser(convId, clientMsgId, serverId, "", "", "", 0).schluessel
        val o = offen(c)
        // zum offenen Alarm gehoerig = noch nicht bestaetigt
        if (o != null && o.convId == convId && k.any { it in o.schluessel }) return false
        return k.isNotEmpty() && k.any { it in bekannt(c) }
    }

    // ── Ausloesen ───────────────────────────────────────────────────────

    /** true = alarmiert oder zum offenen Alarm gelegt; false = schon bekannt, nichts getan. */
    @Synchronized
    fun ausloesen(c: Context, a: Ausloeser): Boolean {
        val app = c.applicationContext
        val jetzt = System.currentTimeMillis()
        val o = offen(app)
        if (o != null && o.convId == a.convId && (System.currentTimeMillis() - o.start) < HOECHSTENS_MS) {
            val neu = a.schluessel - o.schluessel
            if (neu.isNotEmpty() && neu.any { it in bekannt(app) } && (a.schluessel intersect o.schluessel).isEmpty()) {
                return false // eine schon erledigte Nachricht, nicht dieser Alarm
            }
            val besser = a.text.isNotBlank() && !a.erinnerung && (o.text.isBlank() || neu.isNotEmpty() || o.text == TEXT_OHNE)
            val zusammen = o.copy(
                schluessel = o.schluessel + a.schluessel,
                titel = if (besser) a.titel else o.titel,
                absender = if (besser) a.absender else o.absender,
                text = if (besser) a.text else o.text,
                letzter = if (neu.isNotEmpty()) jetzt else o.letzter,
                // die spaeteste bekannte Ausloesezeit zaehlt fuer die Entwarnung
                // (Erinnerungen des Servers zaehlen nicht: sie kommen auch nach der Nachricht)
                ausloeserZeit = if (!a.erinnerung && a.zeit > o.ausloeserZeit) a.zeit else o.ausloeserZeit,
                ausloeserFcm = if (!a.erinnerung && a.zeit > o.ausloeserZeit) a.ausFcm else o.ausloeserFcm,
            )
            merken(app, zusammen)
            bekanntMerken(app, neu)
            // eine wirklich neue Nachricht nach einer Weile: nochmals laut; sonst nur Text nachfuehren
            if (neu.isNotEmpty() && !a.erinnerung && jetzt - o.letzter > ZUSAMMEN_MS) {
                alarmieren(app, zusammen)
                planeWiederholung(app)
            } else if (besser) {
                meldungZeigen(app, zusammen)
                NotfallActivity.aktualisieren()
            }
            return true
        }
        if (a.schluessel.isNotEmpty() && a.schluessel.any { it in bekannt(app) }) return false
        val neu = Offen(a.convId, a.schluessel, a.titel, a.absender, a.text, jetzt, jetzt, if (a.erinnerung) 0L else a.zeit, a.ausFcm)
        merken(app, neu)
        bekanntMerken(app, a.schluessel)
        alarmieren(app, neu)
        planeWiederholung(app)
        return true
    }

    const val TEXT_OHNE = "Notfall – bitte bestätigen."

    /**
     * Wiederhol-Wecker (auch nach Prozess-Ende): erneut alarmieren, solange offen.
     * Vorher fragt der Server, ob die Person schon auf einem anderen Geraet bestaetigt hat
     * ([NotfallKanal.standPruefen]); die Antwort beendet den Alarm nur ueber [standErledigt]
     * und nur, wenn sie zu dieser Abfrage passt ([NotfallStand.darfStillen]). Der
     * Alarm wartet darauf hoechstens [PRUEFEN_MS] - ohne Antwort (kein Netz, Server weg)
     * klingelt er wie bisher. [fertig] am Ende (BroadcastReceiver.goAsync). Nur Haupt-Faden.
     */
    fun wiederhole(c: Context, fertig: () -> Unit = {}) {
        val app = c.applicationContext
        val o = offen(app) ?: return fertig()
        if (System.currentTimeMillis() - o.start > HOECHSTENS_MS) {
            Log.i(TAG, "Notfall: 60 min ohne Bestaetigung - Wiederholung endet")
            allesAus(app, vergessen = true)
            return fertig()
        }
        planeWiederholung(app)
        val p = NotfallPruefung(o.convId, o.start, o.schluessel, System.currentTimeMillis() + PRUEFEN_MS)
        val fragt = o.schluessel.any { NotfallStand.gueltig(it) } && try {
            synchronized(this) { pruefung = p }
            NotfallKanal.standPruefen(app, p)
        } catch (e: Exception) {
            Log.w(TAG, "Stand pruefen", e)
            false
        }
        if (!fragt) {
            synchronized(this) { if (pruefung == p) pruefung = null }
            alarmieren(app, o)
            return fertig()
        }
        haupt.postDelayed({
            try {
                synchronized(this) { if (pruefung == p) pruefung = null } // spaetere Antworten gelten nicht
                // noch derselbe offene Alarm (nicht quittiert, nicht entwarnt)?
                val jetzt = offen(app)
                if (jetzt != null && jetzt.start == o.start) alarmieren(app, jetzt)
            } finally {
                fertig()
            }
        }, PRUEFEN_MS)
    }

    /** Laufende Abfrage beim Server (nur im Speicher: nach Prozess-Ende gilt keine Antwort). */
    private var pruefung: NotfallPruefung? = null

    /**
     * Antwort auf [NotfallKanal.standPruefen]: [bestaetigt] = Schluessel, die der Server als
     * erledigt meldet (bestaetigt auf einem anderen Geraet, entwarnt, geloescht, abgelaufen).
     * Still nur, wenn [NotfallStand.darfStillen] alles bejaht; sonst klingelt es weiter.
     */
    @Synchronized
    fun standErledigt(c: Context, convId: String, start: Long, schluessel: Set<String>, bestaetigt: Set<String>): Boolean {
        val app = c.applicationContext
        val o = offen(app)
        if (!NotfallStand.darfStillen(
                o?.convId, o?.start ?: 0L, o?.schluessel ?: emptySet(), pruefung,
                convId, start, schluessel, bestaetigt, System.currentTimeMillis()
            )
        ) {
            Log.i(TAG, "Notfall: Antwort des Servers passt nicht (mehr) - Alarm bleibt")
            return false
        }
        pruefung = null
        bekanntMerken(app, o!!.schluessel)
        allesAus(app, vergessen = true)
        return true
    }

    /** So lange wartet eine Wiederholung auf die Antwort des Servers (goAsync erlaubt ~10 s). */
    private const val PRUEFEN_MS = 6_000L
    private val haupt = android.os.Handler(android.os.Looper.getMainLooper())

    /** Nach Neustart/Update: offenen Alarm wieder einplanen (er klingelt beim naechsten Termin). */
    fun neuPlanen(c: Context) {
        val o = offen(c) ?: return
        if (System.currentTimeMillis() - o.start > HOECHSTENS_MS) vergessen(c) else planeWiederholung(c)
    }

    private fun wiederholAbsicht(c: Context): PendingIntent = PendingIntent.getBroadcast(
        c.applicationContext, 4306,
        Intent(c.applicationContext, NotfallEmpfang::class.java).setAction(AKTION_WIEDERHOLEN),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    /** Genau, wenn erlaubt (SCHEDULE_EXACT_ALARM); sonst ungenau, aber auch im Ruhezustand. */
    private fun planeWiederholung(c: Context) {
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        val zeit = System.currentTimeMillis() + WIEDERHOLEN_MS
        try {
            if (Build.VERSION.SDK_INT >= 31 && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, zeit, wiederholAbsicht(c))
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, zeit, wiederholAbsicht(c))
            }
        } catch (e: Exception) {
            Log.w(TAG, "Wiederholung planen", e)
        }
    }

    // ── Alarm: Meldung, Vollbild, Sirene ───────────────────────────────

    private fun kanalAnlegen(app: Context) {
        val nm = app.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(KANAL) != null) return
        nm.createNotificationChannel(NotificationChannel(KANAL, "Rosenweg Notfall", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Notfall-Alarm des Rosenweg Messengers, bis „Verstanden“"
            setBypassDnd(true) // wirkt, wenn "Nicht stören" fuer die App freigegeben ist
            setSound(null, null) // die Sirene spielt selbst (Alarm-Lautstaerke)
            enableVibration(false) // Vibration selbst (USAGE_ALARM)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        })
    }

    /** Darf die App den Vollbild-Alarm zeigen? (Android 14+: Freigabe der Person, sonst Banner) */
    fun vollbildErlaubt(c: Context): Boolean =
        Build.VERSION.SDK_INT < 34 || c.getSystemService(NotificationManager::class.java).canUseFullScreenIntent()

    fun meldung(app: Context, o: Offen): Notification {
        kanalAnlegen(app)
        val vollbild = PendingIntent.getActivity(
            app, MELDUNG_ID,
            Intent(app, NotfallActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val verstanden = PendingIntent.getBroadcast(
            app, 4307,
            Intent(app, NotfallEmpfang::class.java).setAction(NotfallEmpfang.AKTION_VERSTANDEN),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val wer = listOf(o.titel, o.absender).filter { it.isNotBlank() }.distinct().joinToString(" · ")
        val b = Notification.Builder(app, KANAL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(if (wer.isBlank()) "🚨 NOTFALL" else "🚨 NOTFALL – $wer")
            .setContentText(o.text.ifBlank { TEXT_OHNE })
            .setStyle(Notification.BigTextStyle().bigText(o.text.ifBlank { TEXT_OHNE }))
            .setCategory(Notification.CATEGORY_ALARM)
            .setColor(0xFFB91C1C.toInt())
            .setOngoing(true)
            .setOnlyAlertOnce(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(vollbild)
            .addAction(Notification.Action.Builder(null, "Verstanden", verstanden).build())
        // Ohne Freigabe (Android 14+) waere der Vollbild-Intent wirkungslos: dann Banner (IMPORTANCE_HIGH)
        if (vollbildErlaubt(app)) b.setFullScreenIntent(vollbild, true)
        return b.build()
    }

    private fun meldungZeigen(app: Context, o: Offen) {
        try {
            app.getSystemService(NotificationManager::class.java).notify(MELDUNG_ID, meldung(app, o))
        } catch (e: Exception) {
            Log.w(TAG, "Notfall-Meldung", e)
        }
    }

    private fun alarmieren(app: Context, o: Offen) {
        Log.w(TAG, "NOTFALL in ${o.convId}")
        meldungZeigen(app, o)
        // Vordergrund-Dienst (mediaPlayback) haelt den Prozess fuer die Sirene am Leben;
        // Start erlaubt nach FCM hoher Prioritaet, genauem Wecker oder sichtbarer App.
        try {
            app.startForegroundService(Intent(app, NotfallSirene::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "Sirenen-Dienst (Sirene laeuft trotzdem)", e)
        }
        Sirene.start(app)
        vibrieren(app)
        weckeBildschirm(app)
        NotfallActivity.aktualisieren()
        // direkt zeigen, wenn Android es erlaubt (App sichtbar); sonst der Vollbild-Intent
        try {
            app.startActivity(Intent(app, NotfallActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
        } catch (e: Exception) {
            Log.w(TAG, "NotfallActivity direkt", e)
        }
    }

    /** Bildschirm einschalten (auch bei aus/gesperrt), 30 s */
    @Suppress("DEPRECATION")
    @SuppressLint("WakelockTimeout")
    private fun weckeBildschirm(c: Context) {
        try {
            c.getSystemService(PowerManager::class.java).newWakeLock(
                PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP or PowerManager.ON_AFTER_RELEASE,
                "RosenwegMessenger:notfall"
            ).acquire(SIRENE_MAX_MS)
        } catch (e: Exception) {
            Log.w(TAG, "Bildschirm wecken", e)
        }
    }

    private fun vibrator(c: Context): Vibrator? = try {
        if (Build.VERSION.SDK_INT >= 31) {
            c.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            c.getSystemService(Vibrator::class.java)
        }
    } catch (_: Exception) {
        null
    }

    private fun vibrieren(c: Context) {
        try {
            val muster = longArrayOf(0, 300, 150, 300, 150, 300, 150, 600, 800)
            val attr = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            @Suppress("DEPRECATION")
            vibrator(c)?.vibrate(VibrationEffect.createWaveform(muster, 0), attr)
        } catch (e: Exception) {
            Log.w(TAG, "Vibration", e)
        }
    }

    fun vibrationAus(c: Context) {
        try {
            vibrator(c)?.cancel()
        } catch (_: Exception) {
        }
    }

    // ── Beenden ─────────────────────────────────────────────────────────

    /** Sirene, Vibration, Meldung, Vollbild, Dienst, Wiederholung aus. */
    private fun allesAus(app: Context, vergessen: Boolean) {
        Sirene.stop(app)
        try {
            app.stopService(Intent(app, NotfallSirene::class.java))
        } catch (_: Exception) {
        }
        app.getSystemService(NotificationManager::class.java)?.cancel(MELDUNG_ID)
        NotfallActivity.schliesseAlle()
        if (vergessen) vergessen(app)
    }

    /** "Verstanden" (Vollbild oder Meldung): aus, Lesebestaetigung in die Warteschlange, senden lassen. */
    @Synchronized
    fun verstanden(c: Context) {
        val app = c.applicationContext
        val o = offen(app)
        allesAus(app, vergessen = true)
        if (o != null) {
            bekanntMerken(app, o.schluessel)
            ausstehendMerken(app, o)
        }
        NotfallKanal.quittungenSenden(app)
    }

    /** Dart hat bestaetigt (Fenster in der App) oder eine eigene Lesebestaetigung gesehen (anderes Geraet). */
    @Synchronized
    fun quittiert(c: Context, convId: String, clientMsgId: String?) {
        val app = c.applicationContext
        val o = offen(app) ?: return
        if (o.convId != convId || (clientMsgId != null && "c:$clientMsgId" !in o.schluessel && o.clientMsgId != null)) return
        bekanntMerken(app, o.schluessel)
        allesAus(app, vergessen = true)
    }

    /**
     * Entwarnung (nur Kanal `notfall`): Sirene und Vollbild aus, sanfter Ton. [zeit] = Versand,
     * 0 = unbekannt. Eine Entwarnung, die vor dem offenen Alarm verschickt wurde (spaet
     * zugestellt), gilt nicht. Aus FCM (Server-Uhr) gegen einen Alarm aus MQTT (Uhr des
     * Absenders) nur mit wenig Spiel; ohne Zeit beendet eine FCM-Entwarnung nur einen Alarm,
     * dessen Zeit auch unbekannt ist.
     */
    @Synchronized
    fun entwarnung(c: Context, convId: String, zeit: Long, ausFcm: Boolean) {
        val app = c.applicationContext
        if (convId != NOTFALL_KANAL) return
        val o = offen(app)
        if (o != null && o.convId != NOTFALL_KANAL) return // Notfall in einem anderen Gespraech (priority emergency)
        val warAktiv = Sirene.laeuft() || o != null
        if (o != null && o.ausloeserZeit > 0) {
            val spiel = when {
                !ausFcm -> UHR_SPIEL_MS // MQTT/Dart: dieselbe Art Uhr wie der Absender
                o.ausloeserFcm -> 0L // beides Server-Uhr
                else -> UHR_SPIEL_FCM_MS
            }
            if ((ausFcm && zeit <= 0) || (zeit > 0 && zeit < o.ausloeserZeit - spiel)) {
                Log.i(TAG, "Entwarnung aelter als der Alarm - gilt nicht")
                return
            }
        }
        if (o != null) bekanntMerken(app, o.schluessel)
        allesAus(app, vergessen = true)
        if (warAktiv) Sirene.entwarnungsTon(app)
    }

    /** Abmelden: alles aus, Warteschlange leer. */
    fun abmelden(c: Context) {
        allesAus(c.applicationContext, vergessen = true)
        prefs(c).edit().remove("ausstehend").remove("bekannt").commit()
    }

    // ── Warteschlange der Lesebestaetigungen ────────────────────────────

    private fun ausstehendMerken(app: Context, o: Offen) {
        val j = JSONObject().put("convId", o.convId).put("zeit", System.currentTimeMillis())
        o.clientMsgId?.let { j.put("clientMsgId", it) }
        o.serverId?.let { j.put("serverId", it) }
        val alt = prefs(app).getStringSet("ausstehend", emptySet()) ?: emptySet()
        prefs(app).edit().putStringSet("ausstehend", alt + j.toString()).commit()
    }

    /** Offene Lesebestaetigungen (hoechstens 24 h alt) als Maps fuer Dart. */
    fun ausstehend(c: Context): List<Map<String, Any?>> {
        val jetzt = System.currentTimeMillis()
        return (prefs(c).getStringSet("ausstehend", emptySet()) ?: emptySet()).mapNotNull {
            try {
                val j = JSONObject(it)
                if (jetzt - j.optLong("zeit") > BEKANNT_MS) return@mapNotNull null
                mapOf(
                    "schluessel" to it,
                    "convId" to j.getString("convId"),
                    "clientMsgId" to (if (j.has("clientMsgId")) j.getString("clientMsgId") else null),
                    "serverId" to (if (j.has("serverId")) j.getLong("serverId") else null),
                )
            } catch (_: Exception) {
                null
            }
        }
    }

    @Synchronized
    fun ausstehendErledigt(c: Context, schluessel: String) {
        val alt = prefs(c).getStringSet("ausstehend", emptySet()) ?: emptySet()
        prefs(c).edit().putStringSet("ausstehend", alt - schluessel).commit()
    }

    /** Text fuer den offenen Alarm nachtragen (FCM kennt nur Kennungen; Dart holt die Nachricht). */
    @Synchronized
    fun textSetzen(c: Context, convId: String, titel: String, absender: String, text: String) {
        val app = c.applicationContext
        val o = offen(app) ?: return
        if (o.convId != convId || text.isBlank()) return
        val neu = o.copy(titel = titel, absender = absender, text = text)
        merken(app, neu)
        meldungZeigen(app, neu)
        NotfallActivity.aktualisieren()
    }

    // ── Freigaben (Einstellungen) ───────────────────────────────────────

    fun rechte(c: Context): Map<String, Boolean> {
        val nm = c.getSystemService(NotificationManager::class.java)
        val am = c.getSystemService(AlarmManager::class.java)
        val pm = c.getSystemService(PowerManager::class.java)
        return mapOf(
            "meldungen" to nm.areNotificationsEnabled(),
            "nichtStoeren" to nm.isNotificationPolicyAccessGranted,
            "vollbild" to vollbildErlaubt(c),
            "wecker" to (Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()),
            "akku" to pm.isIgnoringBatteryOptimizations(c.packageName),
        )
    }

    // ── Sirene (synthetisch, Alarm-Lautstaerke) ─────────────────────────

    object Sirene {
        @Volatile private var faden: Thread? = null
        private var alteLautstaerke = -1
        private var alterKlingelmodus = -1
        private var alterFilter = -1

        fun laeuft() = faden?.isAlive == true

        @Synchronized
        fun start(context: Context) {
            if (laeuft()) return
            lautMachen(context)
            val rate = 22050
            val t = Thread {
                var track: AudioTrack? = null
                try {
                    track = AudioTrack.Builder()
                        .setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_ALARM)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                        .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                        .setBufferSizeInBytes(rate)
                        .setTransferMode(AudioTrack.MODE_STREAM)
                        .build()
                    track.play()
                    val ende = System.currentTimeMillis() + SIRENE_MAX_MS
                    val puffer = ShortArray(rate / 10)
                    var phase = 0.0
                    var zeit = 0.0
                    while (!Thread.currentThread().isInterrupted && System.currentTimeMillis() < ende) {
                        for (i in puffer.indices) {
                            // auf- und abschwellender Ton 600-1200 Hz, Periode 1,6 s
                            val f = 900 + 300 * sin(2 * PI * zeit / 1.6)
                            phase += 2 * PI * f / rate
                            puffer[i] = (sin(phase) * 0.9 * Short.MAX_VALUE).toInt().toShort()
                            zeit += 1.0 / rate
                        }
                        if (track.write(puffer, 0, puffer.size) < 0) break
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Sirene", e)
                } finally {
                    try {
                        track?.stop()
                    } catch (_: Exception) {
                    }
                    track?.release()
                    leiseMachen(context)
                    vibrationAus(context)
                }
            }
            faden = t
            t.start()
        }

        @Synchronized
        fun stop(context: Context) {
            faden?.interrupt()
            faden = null
            vibrationAus(context)
        }

        /** Alarm-Lautstaerke voll; "Nicht stören" kurz aus, wenn die Person das freigegeben hat. */
        private fun lautMachen(context: Context) {
            try {
                val am = context.getSystemService(AudioManager::class.java)
                val nm = context.getSystemService(NotificationManager::class.java)
                val darf = nm.isNotificationPolicyAccessGranted
                if (darf) {
                    if (alterFilter < 0) alterFilter = nm.currentInterruptionFilter
                    nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
                }
                if (alteLautstaerke < 0) alteLautstaerke = am.getStreamVolume(AudioManager.STREAM_ALARM)
                if (alterKlingelmodus < 0) alterKlingelmodus = am.ringerMode
                // lautlos/Vibration: kurz auf normal (ohne Freigabe verbietet Android das bei "Nicht stören")
                if (am.ringerMode != AudioManager.RINGER_MODE_NORMAL) {
                    try {
                        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
                    } catch (e: Exception) {
                        Log.w(TAG, "Klingelmodus", e)
                    }
                }
                am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
            } catch (e: Exception) {
                Log.w(TAG, "laut", e)
            }
        }

        // alterFilter stammt aus currentInterruptionFilter, ist also ein gueltiger Filterwert.
        @SuppressLint("WrongConstant")
        private fun leiseMachen(context: Context) {
            try {
                val am = context.getSystemService(AudioManager::class.java)
                if (alteLautstaerke >= 0) am.setStreamVolume(AudioManager.STREAM_ALARM, alteLautstaerke, 0)
                if (alterKlingelmodus >= 0 && am.ringerMode != alterKlingelmodus) am.ringerMode = alterKlingelmodus
                val nm = context.getSystemService(NotificationManager::class.java)
                if (alterFilter > 0 && nm.isNotificationPolicyAccessGranted) nm.setInterruptionFilter(alterFilter)
            } catch (e: Exception) {
                Log.w(TAG, "zurueck", e)
            } finally {
                alteLautstaerke = -1
                alterFilter = -1
                alterKlingelmodus = -1
            }
        }

        /** Entwarnung: sanfter Zweiklang 660/880 Hz statt Sirene */
        fun entwarnungsTon(context: Context) {
            Thread {
                try {
                    val rate = 22050
                    val dauer = rate * 7 / 10
                    val daten = ShortArray(dauer * 2)
                    for (teil in 0..1) {
                        val f = if (teil == 0) 660.0 else 880.0
                        for (i in 0 until dauer) {
                            val huelle = sin(PI * i / dauer)
                            daten[teil * dauer + i] = (sin(2 * PI * f * i / rate) * huelle * 0.5 * Short.MAX_VALUE).toInt().toShort()
                        }
                    }
                    val track = AudioTrack.Builder()
                        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT).build())
                        .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                        .setBufferSizeInBytes(daten.size * 2)
                        .setTransferMode(AudioTrack.MODE_STATIC)
                        .build()
                    track.write(daten, 0, daten.size)
                    track.play()
                    Thread.sleep(1600)
                    track.release()
                } catch (e: Exception) {
                    Log.w(TAG, "Entwarnungston", e)
                }
            }.start()
        }
    }
}
