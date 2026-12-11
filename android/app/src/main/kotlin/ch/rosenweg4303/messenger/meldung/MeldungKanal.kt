// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.content.BroadcastReceiver
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Kanal "ch.rosenweg4303.messenger/meldung" zwischen den Rosenweg-Meldungen ([ChatMeldungen])
 * und Dart (lib/plattform/meldung_android.dart), in jeder Engine: App, Vordergrund-Dienst und
 * die kurze Engine ohne Fenster ([hintergrundStarten], Einstieg `meldungHintergrund`).
 *
 * Dart -> Kotlin: zeigen, anfrage, weg, anfrageWeg, verknuepfung, bereit, nichtBereit, nehmen, erledigt,
 *                 fehlgeschlagen, zurueck, auftrag, fertig, abmelden
 * Kotlin -> Dart: auftraege (Knoepfe ausfuehren), push (FCM-Datennachricht zeigen)
 *
 * FCM (notfall/NotfallFcm.kt empfaengt jede Datennachricht direkt): Chat-Nachrichten und
 * Verlaufsanfragen kommen ueber [push] hierher. Laeuft eine Engine mit Messenger-Dienst, macht
 * sie die Meldung; sonst die kurze Engine (wie der Notfall-Text, notfall/NotfallKanal.kt). So
 * entsteht jede Meldung in einer Engine, in der dieser Kanal angemeldet ist, und kann Knoepfe
 * haben (die Engine von firebase_messaging kennt die Kanaele der App nicht).
 */
object MeldungKanal {
    const val NAME = "ch.rosenweg4303.messenger/meldung"
    private const val TAG = "RosenwegMeldung"
    private const val HINTERGRUND_MS = 90_000L
    private const val PUSH_WARTEN_MS = 9_000L
    private const val NACHFASSEN_MS = 20_000L

    private val haupt = Handler(Looper.getMainLooper())
    private val bereit = mutableListOf<MethodChannel>()
    private var hintergrund: FlutterEngine? = null
    private val pushes = mutableListOf<Map<String, String>>()
    private val warten = mutableListOf<BroadcastReceiver.PendingResult>()
    private var neueAuftraege = 0
    private var lauf = 0

    fun anmelden(c: Context, messenger: BinaryMessenger): MethodChannel {
        val app = c.applicationContext
        val k = MethodChannel(messenger, NAME)
        k.setMethodCallHandler { call, r ->
            try {
                when (call.method) {
                    "zeigen" -> {
                        ChatMeldungen.nachricht(
                            app, ChatNachricht(
                                meldungId = call.argument<Int>("id") ?: 0,
                                convId = call.argument<String>("convId") ?: "",
                                titel = call.argument<String>("titel") ?: "",
                                absender = call.argument<String>("absender") ?: "",
                                chat = call.argument<String>("chat") ?: "",
                                text = call.argument<String>("text") ?: "",
                                nachricht = call.argument<String>("nachricht") ?: "",
                                zeit = (call.argument<Any>("zeit") as? Number)?.toLong() ?: 0L,
                                antworten = call.argument<Boolean>("antworten") ?: false,
                                konto = call.argument<String>("konto") ?: "",
                            )
                        )
                        r.success(true)
                    }
                    "anfrage" -> {
                        ChatMeldungen.verlaufsanfrage(
                            app, call.argument<String>("anfrage") ?: "", call.argument<String>("name") ?: "unbekannt",
                            (call.argument<Any>("zeit") as? Number)?.toLong() ?: 0L, call.argument<String>("fingerabdruck") ?: "",
                            call.argument<String>("konto") ?: "",
                        )
                        r.success(true)
                    }
                    "weg" -> {
                        ChatMeldungen.weg(app, call.argument<Int>("id") ?: 0)
                        r.success(true)
                    }
                    "anfrageWeg" -> {
                        ChatMeldungen.weg(app, ChatMeldungen.verlaufId(call.argument<String>("anfrage") ?: ""))
                        r.success(true)
                    }
                    "verknuepfung" -> {
                        ChatVerknuepfungen.benutzt(app, call.argument<String>("convId") ?: "", call.argument<String>("titel") ?: "")
                        r.success(true)
                    }
                    "bereit" -> {
                        synchronized(bereit) { if (k !in bereit) bereit.add(k) }
                        r.success(true)
                    }
                    "nichtBereit" -> {
                        synchronized(bereit) { bereit.remove(k) }
                        r.success(true)
                    }
                    // nur Auftraege der Person, die in dieser Engine angemeldet ist
                    "nehmen" -> {
                        val konto = call.argument<String>("konto") ?: ""
                        r.success(AuftragsSpeicher.mit(app) { it.nehmen(System.currentTimeMillis(), konto) }.map { it.alsMap() })
                    }
                    "erledigt" -> {
                        AuftragsSpeicher.mit(app) { it.erledigt(call.argument<String>("schluessel") ?: "") }
                        r.success(true)
                    }
                    "fehlgeschlagen" -> {
                        val a = AuftragsSpeicher.mit(app) { it.erledigt(call.argument<String>("schluessel") ?: "") }
                        if (a != null) ChatMeldungen.fehler(app, a, call.argument<String>("text") ?: "")
                        r.success(true)
                    }
                    "zurueck" -> {
                        AuftragsSpeicher.mit(app) { it.zurueck(call.argument<String>("schluessel") ?: "") }
                        r.success(true)
                    }
                    "auftrag" -> {
                        val p = synchronized(pushes) { pushes.toList().also { pushes.clear() } }
                        neueAuftraege = 0
                        r.success(mapOf("pushes" to p, "auftraege" to AuftragsSpeicher.mit(app) { it.offen(System.currentTimeMillis()) }))
                    }
                    "fertig" -> {
                        // inzwischen Neues gekommen: weiter (die Engine laeuft schon)
                        val weiter = synchronized(pushes) { pushes.isNotEmpty() } || neueAuftraege > 0
                        r.success(!weiter)
                        if (!weiter) haupt.post { hintergrundBeenden() }
                    }
                    "abmelden" -> {
                        AuftragsSpeicher.leeren(app)
                        ChatMeldungen.alleWeg(app)
                        ChatVerknuepfungen.alleEntfernen(app)
                        r.success(true)
                    }
                    else -> r.notImplemented()
                }
            } catch (e: Exception) {
                r.error("meldung", e.message, null)
            }
        }
        return k
    }

    fun abmelden(k: MethodChannel?) {
        if (k == null) return
        k.setMethodCallHandler(null)
        synchronized(bereit) { bereit.remove(k) }
    }

    /** Knopf gedrueckt: laufende Engines fragen, sonst (oder wenn keine es schafft) die kurze Engine. */
    fun auftraegeAusfuehren(c: Context) {
        val app = c.applicationContext
        haupt.post {
            neueAuftraege++
            val alle = synchronized(bereit) { bereit.toList() }
            if (alle.isEmpty()) {
                hintergrundStarten(app)
                return@post
            }
            alle.forEach { it.invokeMethod("auftraege", null) }
            haupt.postDelayed({
                if (hintergrund == null && AuftragsSpeicher.mit(app) { it.offen(System.currentTimeMillis()) }) hintergrundStarten(app)
            }, NACHFASSEN_MS)
        }
    }

    /**
     * FCM-Datennachricht (Chat oder Verlaufsanfrage) zu einer Meldung machen. [p] (goAsync des
     * Empfaengers) haelt den Prozess wach, bis die Meldung steht (hoechstens 9 s).
     */
    fun push(c: Context, daten: Map<String, String>, p: BroadcastReceiver.PendingResult?) {
        val app = c.applicationContext
        haupt.post {
            val alle = synchronized(bereit) { bereit.toList() }
            if (alle.isNotEmpty()) {
                alle.first().invokeMethod("push", daten)
                p?.finish()
                return@post
            }
            synchronized(pushes) { pushes.add(daten) }
            if (p != null) {
                warten.add(p)
                haupt.postDelayed({ if (warten.remove(p)) p.finish() }, PUSH_WARTEN_MS)
            }
            hintergrundStarten(app)
        }
    }

    /** Engine ohne Fenster, Einstieg `meldungHintergrund`; endet mit "fertig" oder nach 90 s. Nur Haupt-Faden. */
    private fun hintergrundStarten(app: Context) {
        if (hintergrund != null) return
        try {
            val lader = FlutterInjector.instance().flutterLoader()
            lader.startInitialization(app)
            lader.ensureInitializationComplete(app, null)
            val e = FlutterEngine(app)
            anmelden(app, e.dartExecutor.binaryMessenger)
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(lader.findAppBundlePath(), "meldungHintergrund"))
            hintergrund = e
            val dieser = ++lauf
            // nur diese Engine beenden, nicht eine spaetere
            haupt.postDelayed({ if (lauf == dieser) hintergrundBeenden() }, HINTERGRUND_MS)
        } catch (x: Exception) {
            Log.w(TAG, "Hintergrund-Engine", x)
        }
    }

    private fun hintergrundBeenden() {
        warten.toList().forEach { it.finish() }
        warten.clear()
        val e = hintergrund ?: return
        hintergrund = null
        try {
            e.destroy()
        } catch (_: Exception) {
        }
    }
}
