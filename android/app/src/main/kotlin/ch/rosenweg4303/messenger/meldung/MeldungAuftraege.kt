// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom

/**
 * Ein Knopf aus einer Rosenweg-Meldung, den eine Dart-Engine mit Messenger-Verbindung
 * ausfuehrt (lib/plattform/meldung_android.dart, `auftragAusfuehren`):
 *
 *  - [ANTWORTEN]: [text] in [convId] senden (feste [clientMsgId]: doppelt ausgefuehrt = eine Nachricht)
 *  - [GELESEN]: [convId] als gelesen melden
 *  - [VERLAUF]: Verlaufsanfrage [anfrage] bestaetigen ([ok]) oder ablehnen; nur wenn der
 *    Schluessel der offenen Anfrage noch [fingerabdruck] hat (das, was die Person gesehen hat)
 *
 * [konto]: Person (userId), fuer die die Meldung gezeigt wurde. Ausgefuehrt wird nur fuer
 * dieselbe Person (Abmelden, Personenwechsel am geteilten Telefon: Auftrag verworfen).
 *
 * [vergeben]: Zeit, zu der eine Engine ihn genommen hat (0 = frei). Zwei Engines (App und
 * Vordergrund-Dienst) nehmen ihn so nie gleichzeitig; meldet sich die Engine nicht innert
 * [AuftragsListe.SPERRE_MS] zurueck, ist er wieder frei.
 */
data class Auftrag(
    val schluessel: String,
    val art: String,
    val convId: String = "",
    val text: String = "",
    val clientMsgId: String = "",
    val anfrage: String = "",
    val ok: Boolean = false,
    val fingerabdruck: String = "",
    val meldungId: Int = 0,
    val titel: String = "",
    val konto: String = "",
    val zeit: Long = 0L,
    var vergeben: Long = 0L,
) {
    companion object {
        const val ANTWORTEN = "antworten"
        const val GELESEN = "gelesen"
        const val VERLAUF = "verlauf"
    }

    /** Fuer den Kanal nach Dart. */
    fun alsMap(): Map<String, Any?> = mapOf(
        "schluessel" to schluessel, "art" to art, "convId" to convId, "text" to text,
        "clientMsgId" to clientMsgId, "anfrage" to anfrage, "ok" to ok, "fingerabdruck" to fingerabdruck,
        "konto" to konto,
    )
}

/** Warteschlange der Auftraege (reine Logik, ohne Android; AuftragsListeTest). */
class AuftragsListe(val liste: MutableList<Auftrag> = mutableListOf()) {
    companion object {
        /** So lange gehoert ein genommener Auftrag der Engine, die ihn hat. */
        const val SPERRE_MS = 60_000L

        /** Aeltere Auftraege verfallen (eine Antwort von gestern waere eine Ueberraschung). */
        const val HOECHSTENS_MS = 6 * 60 * 60_000L
    }

    fun hinzu(a: Auftrag) {
        // "Gelesen" fuer denselben Chat nur einmal
        if (a.art == Auftrag.GELESEN && liste.any { it.art == Auftrag.GELESEN && it.convId == a.convId && it.vergeben == 0L }) return
        // dieselbe Verlaufsanfrage: der letzte Knopf gilt
        if (a.art == Auftrag.VERLAUF) liste.removeAll { it.art == Auftrag.VERLAUF && it.anfrage == a.anfrage && it.vergeben == 0L }
        liste.add(a)
    }

    /**
     * Freie (oder verwaiste) Auftraege fuer [konto] nehmen; verfallene und solche einer anderen
     * Person (oder ohne Person) fallen weg.
     */
    fun nehmen(jetzt: Long, konto: String): List<Auftrag> {
        liste.removeAll { jetzt - it.zeit > HOECHSTENS_MS || it.konto.isEmpty() || it.konto != konto }
        val frei = liste.filter { it.vergeben == 0L || jetzt - it.vergeben > SPERRE_MS }
        frei.forEach { it.vergeben = jetzt }
        return frei.map { it.copy() }
    }

    fun offen(jetzt: Long): Boolean = liste.any { jetzt - it.zeit <= HOECHSTENS_MS && (it.vergeben == 0L || jetzt - it.vergeben > SPERRE_MS) }

    fun erledigt(schluessel: String): Auftrag? {
        val a = liste.firstOrNull { it.schluessel == schluessel } ?: return null
        liste.remove(a)
        return a
    }

    /** Engine konnte (noch) nicht: wieder frei fuer die naechste. */
    fun zurueck(schluessel: String) {
        liste.firstOrNull { it.schluessel == schluessel }?.vergeben = 0L
    }
}

/** Kennungen wie lib/messenger/protokoll.dart `neueClientMsgId` (`c_<ms>_<6 Zeichen>`). */
object Kennung {
    private const val ZEICHEN = "0123456789abcdefghijklmnopqrstuvwxyz"
    private val zufall = SecureRandom()

    fun clientMsgId(jetzt: Long = System.currentTimeMillis()): String =
        "c_${jetzt}_" + (1..6).map { ZEICHEN[zufall.nextInt(ZEICHEN.length)] }.joinToString("")

    fun schluessel(): String = (1..16).map { ZEICHEN[zufall.nextInt(ZEICHEN.length)] }.joinToString("")
}

/** Die Warteschlange ueberlebt einen Neustart des Prozesses (SharedPreferences). */
object AuftragsSpeicher {
    private const val DATEI = "messenger_meldung_auftraege"
    private const val SCHLUESSEL = "liste"
    private val sperre = Any()

    private fun lesen(c: Context): AuftragsListe {
        val roh = c.getSharedPreferences(DATEI, Context.MODE_PRIVATE).getString(SCHLUESSEL, null) ?: return AuftragsListe()
        val l = mutableListOf<Auftrag>()
        try {
            val a = JSONArray(roh)
            for (i in 0 until a.length()) {
                val o = a.getJSONObject(i)
                l.add(
                    Auftrag(
                        schluessel = o.optString("schluessel"), art = o.optString("art"), convId = o.optString("convId"),
                        text = o.optString("text"), clientMsgId = o.optString("clientMsgId"), anfrage = o.optString("anfrage"),
                        ok = o.optBoolean("ok"), fingerabdruck = o.optString("fingerabdruck"), meldungId = o.optInt("meldungId"),
                        titel = o.optString("titel"), konto = o.optString("konto"), zeit = o.optLong("zeit"),
                        vergeben = o.optLong("vergeben"),
                    )
                )
            }
        } catch (_: Exception) {
        }
        return AuftragsListe(l)
    }

    private fun schreiben(c: Context, l: AuftragsListe) {
        val a = JSONArray()
        for (x in l.liste) {
            a.put(
                JSONObject().put("schluessel", x.schluessel).put("art", x.art).put("convId", x.convId).put("text", x.text)
                    .put("clientMsgId", x.clientMsgId).put("anfrage", x.anfrage).put("ok", x.ok)
                    .put("fingerabdruck", x.fingerabdruck).put("meldungId", x.meldungId).put("titel", x.titel).put("konto", x.konto)
                    .put("zeit", x.zeit).put("vergeben", x.vergeben)
            )
        }
        c.getSharedPreferences(DATEI, Context.MODE_PRIVATE).edit().putString(SCHLUESSEL, a.toString()).apply()
    }

    fun <T> mit(c: Context, f: (AuftragsListe) -> T): T = synchronized(sperre) {
        val l = lesen(c.applicationContext)
        val r = f(l)
        schreiben(c.applicationContext, l)
        r
    }

    fun leeren(c: Context) = synchronized(sperre) {
        c.applicationContext.getSharedPreferences(DATEI, Context.MODE_PRIVATE).edit().clear().apply()
    }
}
