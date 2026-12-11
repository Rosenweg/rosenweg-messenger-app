// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import ch.rosenweg4303.messenger.meldung.MeldungKanal

/**
 * FCM direkt in Kotlin: derselbe Broadcast (`com.google.android.c2dm.intent.RECEIVE`), den
 * auch firebase_messaging empfaengt (FlutterFirebaseMessagingReceiver) - beide bekommen ihn.
 * So klingelt der Notfall, ohne dass ein Dart-Isolate starten muss. Der message-store schickt
 * nur Kennungen (`typ, convId, msgId, kind, notfall`):
 *
 *  - `typ=nachricht, notfall=1` oder `typ=notfall-erinnerung` -> Alarm
 *  - `typ=nachricht, notfall=0` im Kanal `notfall`            -> Entwarnung (dort ist jede
 *    Nachricht ein Notfall, ausser `clear` oder Stoppwort)
 *
 * Nur Google Play darf senden: im Manifest exported mit
 * `android:permission="com.google.android.c2dm.permission.SEND"` (wie firebase_messaging).
 *
 * Den Text holt danach Dart ([NotfallKanal.hintergrundStarten], `notfallHintergrund`).
 *
 * Alle anderen Chat-Nachrichten und Verlaufsanfragen gehen an [MeldungKanal.push]: die Meldung
 * mit Knoepfen ("Antworten", "Als gelesen markieren", "Bestätigen") entsteht in einer Engine
 * der App (lib/plattform/meldung_android.dart), nicht in der von firebase_messaging.
 */
class NotfallFcm : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val e = intent.extras ?: return
        val art = e.getString("message_type")
        if (art != null && art != "gcm") return // deleted_messages, send_error …
        val typ = e.getString("typ") ?: return
        if (typ == "verlaufsanfrage") return chatMeldung(context, e)
        val conv = e.getString("convId") ?: return
        val notfall = e.getString("notfall") == "1"
        val sid = e.getString("msgId")?.toLongOrNull()
        val zeit = sendezeit(e)
        try {
            if (typ == "notfall-erinnerung" || (typ == "nachricht" && notfall)) {
                val neu = NotfallAlarm.ausloesen(
                    context,
                    NotfallAlarm.Ausloeser(
                        convId = conv, clientMsgId = null, serverId = sid,
                        titel = if (conv == NotfallAlarm.NOTFALL_KANAL) "Notfall" else "",
                        absender = "", text = "", zeit = zeit,
                        erinnerung = typ == "notfall-erinnerung",
                        ausFcm = true,
                    )
                )
                if (neu) NotfallKanal.textHolen(context, conv, sid)
            } else if (typ == "nachricht" && conv == NotfallAlarm.NOTFALL_KANAL && !notfall) {
                NotfallAlarm.entwarnung(context, conv, zeit, ausFcm = true)
            } else if (typ == "nachricht") {
                chatMeldung(context, e)
            }
        } catch (x: Exception) {
            Log.w("RosenwegNotfall", "FCM", x)
        }
    }

    /** Meldung ueber eine Engine der App (Text holen, DM entschluesseln, Knoepfe). */
    private fun chatMeldung(c: Context, e: android.os.Bundle) {
        val daten = mutableMapOf<String, String>()
        for (k in listOf("typ", "convId", "msgId", "kind", "notfall")) e.getString(k)?.let { daten[k] = it }
        MeldungKanal.push(c, daten, goAsync())
    }

    /** google.sent_time: je nach Fassung Long oder Text. */
    @Suppress("DEPRECATION")
    private fun sendezeit(e: android.os.Bundle): Long = when (val t = e.get("google.sent_time")) {
        is Long -> t
        is String -> t.toLongOrNull() ?: 0L
        is Number -> t.toLong()
        else -> 0L
    }
}
