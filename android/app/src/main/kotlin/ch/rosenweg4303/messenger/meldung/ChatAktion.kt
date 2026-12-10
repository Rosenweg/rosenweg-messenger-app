// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.RemoteInput

/**
 * Knoepfe der Rosenweg-Meldungen (wie DirectReplyReceiver/MarkAsReadReceiver der Kotlin-App,
 * Zweig isRosenwegThread): legt einen [Auftrag] in die Warteschlange und laesst ihn von einer
 * Engine mit Messenger-Verbindung ausfuehren ([MeldungKanal.auftraegeAusfuehren]) – der App,
 * dem Vordergrund-Dienst oder, wenn keine laeuft, einer kurzen Engine ohne Fenster.
 *
 * Nicht exportiert: nur die eigenen PendingIntents der Meldungen kommen hier an.
 */
class ChatAktion : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val c = context.applicationContext
        val jetzt = System.currentTimeMillis()
        val a = when (intent.action) {
            ChatMeldungen.AKTION_ANTWORTEN -> {
                val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(ChatMeldungen.ANTWORT)?.toString()?.trim()
                val conv = intent.getStringExtra("convId") ?: return
                if (text.isNullOrEmpty()) return
                val id = intent.getIntExtra("meldungId", 0)
                val titel = intent.getStringExtra("titel") ?: ""
                ChatMeldungen.geantwortet(c, id, conv, titel, text)
                Auftrag(
                    schluessel = Kennung.schluessel(), art = Auftrag.ANTWORTEN, convId = conv, text = text,
                    clientMsgId = Kennung.clientMsgId(jetzt), meldungId = id, titel = titel, zeit = jetzt,
                )
            }
            ChatMeldungen.AKTION_GELESEN -> {
                val conv = intent.getStringExtra("convId") ?: return
                ChatMeldungen.weg(c, intent.getIntExtra("meldungId", 0))
                Auftrag(schluessel = Kennung.schluessel(), art = Auftrag.GELESEN, convId = conv, zeit = jetzt)
            }
            ChatMeldungen.AKTION_BESTAETIGEN, ChatMeldungen.AKTION_ABLEHNEN -> {
                val e = verlaufEntscheid(intent.action, intent.data?.scheme, intent.data?.host, intent.data?.pathSegments, intent.getStringExtra("anfrage"))
                    ?: return
                ChatMeldungen.weg(c, ChatMeldungen.verlaufId(e.first))
                Auftrag(
                    schluessel = Kennung.schluessel(), art = Auftrag.VERLAUF, anfrage = e.first, ok = e.second,
                    fingerabdruck = intent.getStringExtra("fingerabdruck") ?: "", zeit = jetzt,
                )
            }
            else -> return
        }
        AuftragsSpeicher.mit(c) { it.hinzu(a) }
        MeldungKanal.auftraegeAusfuehren(c)
    }

    companion object {
        /**
         * (Anfrage-ID, bestaetigen) wie `verlaufEntscheid` der Kotlin-App: nur wenn Aktion,
         * Data-URI (rosenweg://verlauf/<id>/confirm|deny) und Extra zusammenpassen.
         */
        fun verlaufEntscheid(aktion: String?, schema: String?, host: String?, pfad: List<String>?, id: String?): Pair<String, Boolean>? {
            val ja = aktion == ChatMeldungen.AKTION_BESTAETIGEN
            if (!ja && aktion != ChatMeldungen.AKTION_ABLEHNEN) return null
            if (schema != "rosenweg" || host != "verlauf" || pfad == null || id.isNullOrEmpty()) return null
            val passt = pfad.size == 2 && pfad[0] == id && pfad[1] == (if (ja) "confirm" else "deny")
            return if (passt) id to ja else null
        }
    }
}
