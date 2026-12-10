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
                // Chat, Meldung und Person nur aus der URI (Extras kann fillIn ueberschreiben)
                val z = chatZiel(intent.action, intent.data?.scheme, intent.data?.host, intent.data?.pathSegments) ?: return
                if (text.isNullOrEmpty()) return
                val titel = intent.getStringExtra("titel") ?: ""
                ChatMeldungen.geantwortet(c, z.meldungId, z.convId, z.konto, titel, text)
                Auftrag(
                    schluessel = Kennung.schluessel(), art = Auftrag.ANTWORTEN, convId = z.convId, text = text,
                    clientMsgId = Kennung.clientMsgId(jetzt), meldungId = z.meldungId, titel = titel, konto = z.konto, zeit = jetzt,
                )
            }
            ChatMeldungen.AKTION_GELESEN -> {
                val z = chatZiel(intent.action, intent.data?.scheme, intent.data?.host, intent.data?.pathSegments) ?: return
                ChatMeldungen.weg(c, z.meldungId)
                Auftrag(schluessel = Kennung.schluessel(), art = Auftrag.GELESEN, convId = z.convId, konto = z.konto, zeit = jetzt)
            }
            ChatMeldungen.AKTION_BESTAETIGEN, ChatMeldungen.AKTION_ABLEHNEN -> {
                val e = verlaufEntscheid(intent.action, intent.data?.scheme, intent.data?.host, intent.data?.pathSegments, intent.getStringExtra("anfrage"))
                    ?: return
                ChatMeldungen.weg(c, ChatMeldungen.verlaufId(e.anfrage))
                Auftrag(
                    schluessel = Kennung.schluessel(), art = Auftrag.VERLAUF, anfrage = e.anfrage, ok = e.ok,
                    fingerabdruck = intent.getStringExtra("fingerabdruck") ?: "", konto = e.konto, zeit = jetzt,
                )
            }
            else -> return
        }
        AuftragsSpeicher.mit(c) { it.hinzu(a) }
        MeldungKanal.auftraegeAusfuehren(c)
    }

    /** Chat-Knopf: Chat, Meldung, Person (aus der URI). */
    data class ChatZiel(val convId: String, val meldungId: Int, val konto: String)

    /** Verlaufs-Knopf: Anfrage, bestaetigen, Person (aus der URI). */
    data class VerlaufZiel(val anfrage: String, val ok: Boolean, val konto: String)

    companion object {
        /**
         * Ziel eines Chat-Knopfs nur aus der Data-URI rosenweg://chat/<convId>/<meldungId>/<konto>/<knopf>;
         * der Knopf in der URI muss zur Aktion passen, die Person darf nicht leer sein.
         */
        fun chatZiel(aktion: String?, schema: String?, host: String?, pfad: List<String>?): ChatZiel? {
            if (aktion != ChatMeldungen.AKTION_ANTWORTEN && aktion != ChatMeldungen.AKTION_GELESEN) return null
            if (schema != "rosenweg" || host != "chat" || pfad == null || pfad.size != 4) return null
            if (pfad[3] != ChatMeldungen.knopf(aktion)) return null
            val id = pfad[1].toIntOrNull() ?: return null
            if (pfad[0].isEmpty() || pfad[2].isEmpty()) return null
            return ChatZiel(pfad[0], id, pfad[2])
        }

        /**
         * Wie `verlaufEntscheid` der Kotlin-App: nur wenn Aktion, Data-URI
         * (rosenweg://verlauf/<id>/<konto>/confirm|deny) und Extra zusammenpassen.
         */
        fun verlaufEntscheid(aktion: String?, schema: String?, host: String?, pfad: List<String>?, id: String?): VerlaufZiel? {
            val ja = aktion == ChatMeldungen.AKTION_BESTAETIGEN
            if (!ja && aktion != ChatMeldungen.AKTION_ABLEHNEN) return null
            if (schema != "rosenweg" || host != "verlauf" || pfad == null || id.isNullOrEmpty()) return null
            val passt = pfad.size == 3 && pfad[0] == id && pfad[1].isNotEmpty() && pfad[2] == (if (ja) "confirm" else "deny")
            return if (passt) VerlaufZiel(id, ja, pfad[1]) else null
        }
    }
}
