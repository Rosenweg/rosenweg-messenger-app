// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Kanal "ch.rosenweg4303.messenger/notfall" zwischen [NotfallAlarm] und Dart
 * (lib/plattform/notfall_android.dart), in jeder Engine: App, Vordergrund-Dienst und die
 * kurze Hintergrund-Engine ([hintergrundStarten]).
 *
 * Dart -> Kotlin: bereit, weg, ausloesen, entwarnung, quittiert, istBekannt, ausstehend, erledigt,
 *                 auftrag, text, fertig, rechte, rechtOeffnen, abmelden
 * Kotlin -> Dart: quittungenSenden (eine Engine mit Messenger-Verbindung sendet die
 *                 Warteschlange der Lesebestaetigungen)
 *
 * Lesebestaetigung ohne Oberflaeche (Entscheid in docs/aufbau.md): Laeuft keine Engine mit
 * Messenger-Dienst, startet [hintergrundStarten] eine Engine ohne Fenster mit dem Einstieg
 * `notfallHintergrund` (lib/main.dart). Sie verbindet kurz (eigene MQTT-Client-ID `ntf_…`),
 * sendet die Bestaetigungen ueber den bestehenden Dart-Weg (receipt/<conv>/<uid>) und holt
 * fuer einen FCM-Alarm den Text. Geht das nicht, bleiben sie in der Warteschlange und
 * gehen beim naechsten Start einer Engine hinaus.
 */
object NotfallKanal {
    const val NAME = "ch.rosenweg4303.messenger/notfall"
    private const val TAG = "RosenwegNotfall"
    private const val HINTERGRUND_MS = 90_000L

    private val haupt = Handler(Looper.getMainLooper())
    private val kanaele = mutableListOf<MethodChannel>()
    private var hintergrund: FlutterEngine? = null
    private var textAuftrag: Map<String, Any?>? = null
    private var pruefAuftrag: Map<String, Any?>? = null

    /**
     * In einer Engine anmelden. Senden kann sie erst, wenn Dart dort einen MessengerDienst
     * hat und "bereit" ruft (App nach der Anmeldung, Vordergrund-Dienst); "weg" beim Ende.
     */
    fun anmelden(c: Context, messenger: BinaryMessenger): MethodChannel {
        val app = c.applicationContext
        val k = MethodChannel(messenger, NAME)
        k.setMethodCallHandler { call, r ->
            try {
                when (call.method) {
                    "ausloesen" -> r.success(
                        NotfallAlarm.ausloesen(
                            app, NotfallAlarm.Ausloeser(
                                convId = call.argument<String>("convId") ?: "",
                                clientMsgId = call.argument<String>("clientMsgId"),
                                serverId = (call.argument<Any>("serverId") as? Number)?.toLong(),
                                titel = call.argument<String>("titel") ?: "",
                                absender = call.argument<String>("absender") ?: "",
                                text = call.argument<String>("text") ?: "",
                                zeit = (call.argument<Any>("zeit") as? Number)?.toLong() ?: 0L,
                            )
                        )
                    )
                    "entwarnung" -> {
                        NotfallAlarm.entwarnung(
                            app, call.argument<String>("convId") ?: NotfallAlarm.NOTFALL_KANAL,
                            (call.argument<Any>("zeit") as? Number)?.toLong() ?: 0L, ausFcm = false
                        )
                        r.success(true)
                    }
                    "quittiert" -> {
                        NotfallAlarm.quittiert(app, call.argument<String>("convId") ?: "", call.argument<String>("clientMsgId"))
                        r.success(true)
                    }
                    "standErledigt" -> r.success(
                        NotfallAlarm.standErledigt(
                            app, call.argument<String>("convId") ?: "",
                            (call.argument<Any>("start") as? Number)?.toLong() ?: -1L,
                            (call.argument<List<Any?>>("schluessel") ?: emptyList()).mapNotNull { it as? String }.toSet(),
                            (call.argument<List<Any?>>("bestaetigt") ?: emptyList()).mapNotNull { it as? String }.toSet(),
                        )
                    )
                    "istBekannt" -> r.success(
                        NotfallAlarm.istBekannt(
                            app, call.argument<String>("convId") ?: "", call.argument<String>("clientMsgId"),
                            (call.argument<Any>("serverId") as? Number)?.toLong()
                        )
                    )
                    "bereit" -> {
                        synchronized(kanaele) { if (k !in kanaele) kanaele.add(k) }
                        r.success(true)
                    }
                    "weg" -> {
                        synchronized(kanaele) { kanaele.remove(k) }
                        r.success(true)
                    }
                    "ausstehend" -> r.success(NotfallAlarm.ausstehend(app))
                    "erledigt" -> {
                        NotfallAlarm.ausstehendErledigt(app, call.argument<String>("schluessel") ?: "")
                        r.success(true)
                    }
                    "auftrag" -> r.success(
                        mapOf("text" to textAuftrag, "quittungen" to NotfallAlarm.ausstehend(app), "pruefen" to pruefAuftrag.also { pruefAuftrag = null })
                    )
                    "text" -> {
                        NotfallAlarm.textSetzen(
                            app, call.argument<String>("convId") ?: "", call.argument<String>("titel") ?: "",
                            call.argument<String>("absender") ?: "", call.argument<String>("text") ?: ""
                        )
                        r.success(true)
                    }
                    "fertig" -> {
                        r.success(true)
                        haupt.post { hintergrundBeenden() }
                    }
                    "rechte" -> r.success(NotfallAlarm.rechte(app))
                    "rechtOeffnen" -> r.success(rechtOeffnen(app, call.argument<String>("recht") ?: ""))
                    "abmelden" -> {
                        NotfallAlarm.abmelden(app)
                        r.success(true)
                    }
                    else -> r.notImplemented()
                }
            } catch (e: Exception) {
                r.error("notfall", e.message, null)
            }
        }
        return k
    }

    fun abmelden(k: MethodChannel?) {
        if (k == null) return
        k.setMethodCallHandler(null)
        synchronized(kanaele) { kanaele.remove(k) }
    }

    /** Warteschlange senden lassen: von einer laufenden Engine, sonst von der Hintergrund-Engine. */
    fun quittungenSenden(c: Context) {
        haupt.post {
            val alle = synchronized(kanaele) { kanaele.toList() }
            if (alle.isNotEmpty()) {
                alle.forEach { it.invokeMethod("quittungenSenden", null) }
            } else {
                hintergrundStarten(c.applicationContext)
            }
        }
    }

    /**
     * Vor einer Wiederholung beim Server fragen, ob die Person schon auf einem anderen Geraet
     * bestaetigt hat bzw. entwarnt ist (GET /api/notfall/stand); Dart antwortet mit
     * "standErledigt" (convId, start, schluessel, bestaetigt), Kotlin prueft die Antwort.
     * Laufende Engines mit Messenger-Dienst fragen selbst, sonst die Hintergrund-Engine.
     * Nur Haupt-Faden. -> true = Abfrage unterwegs (der Alarm wartet kurz darauf).
     */
    fun standPruefen(c: Context, p: NotfallPruefung): Boolean {
        val auftrag = mapOf("convId" to p.convId, "start" to p.start, "schluessel" to p.schluessel.toList())
        val alle = synchronized(kanaele) { kanaele.toList() }
        if (alle.isNotEmpty()) {
            alle.forEach { it.invokeMethod("standPruefen", auftrag) }
            return true
        }
        if (hintergrund != null) return false // laeuft schon mit einem anderen Auftrag
        pruefAuftrag = auftrag
        hintergrundStarten(c.applicationContext)
        return hintergrund != null
    }

    /** FCM-Alarm: Text der Nachricht holen (nur wenn keine Engine mit Verbindung laeuft - die bekommt ihn per MQTT). */
    fun textHolen(c: Context, convId: String, serverId: Long?) {
        haupt.post {
            if (synchronized(kanaele) { kanaele.isNotEmpty() }) return@post
            textAuftrag = mapOf("convId" to convId, "msgId" to serverId?.toString(), "typ" to "nachricht", "notfall" to "1")
            hintergrundStarten(c.applicationContext)
        }
    }

    /** Engine ohne Fenster, Einstieg `notfallHintergrund`; beendet sich mit "fertig" oder nach 90 s. Nur Haupt-Faden. */
    private fun hintergrundStarten(app: Context) {
        if (hintergrund != null) return
        try {
            val lader = FlutterInjector.instance().flutterLoader()
            lader.startInitialization(app)
            lader.ensureInitializationComplete(app, null)
            val e = FlutterEngine(app)
            anmelden(app, e.dartExecutor.binaryMessenger)
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(lader.findAppBundlePath(), "notfallHintergrund"))
            hintergrund = e
            haupt.postDelayed({ hintergrundBeenden() }, HINTERGRUND_MS)
        } catch (x: Exception) {
            Log.w(TAG, "Hintergrund-Engine", x)
        }
    }

    private fun hintergrundBeenden() {
        textAuftrag = null
        pruefAuftrag = null
        val e = hintergrund ?: return
        hintergrund = null
        try {
            e.destroy()
        } catch (_: Exception) {
        }
    }

    /** Einstellungen fuer eine Freigabe oeffnen. */
    private fun rechtOeffnen(c: Context, recht: String): Boolean {
        val paket = Uri.parse("package:${c.packageName}")
        val i = when (recht) {
            "nichtStoeren" -> Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
            "vollbild" -> if (Build.VERSION.SDK_INT >= 34) Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, paket) else null
            "wecker" -> if (Build.VERSION.SDK_INT >= 31) Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, paket) else null
            "meldungen" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, c.packageName)
            // ohne REQUEST_IGNORE_BATTERY_OPTIMIZATIONS: die Liste oeffnen, die Person waehlt selbst
            "akku" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            else -> null
        } ?: return false
        return try {
            c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            try {
                c.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, paket).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (_: Exception) {
                false
            }
        }
    }
}
