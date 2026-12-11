// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Was die SMS-App zusaetzlich zum SMS-Speicher von Android merkt (wie die
 * Room-Tabellen und Config.kt des Kotlin-Forks): Einstellungen, angeheftete
 * und archivierte Gespraeche, Papierkorb, eigene Namen, Entwuerfe, gesperrte
 * Stichwoerter, geplante Nachrichten, SIM je Gespraech.
 *
 * Jeder Eintrag ist ein JSON-Text; die App (Dart) liest und schreibt sie ueber
 * den Kanal, die Empfaenger hier lesen sie direkt (Sperren, Archiv,
 * Zustellberichte, Sperrbildschirm, geplante Nachrichten).
 */
object SmsZusatz {
    const val EINSTELLUNGEN = "einstellungen"
    const val ANGEHEFTET = "angeheftet"
    const val ARCHIV = "archiv"
    const val PAPIERKORB = "papierkorb"
    const val NAMEN = "namen"
    const val ENTWUERFE = "entwuerfe"
    const val STICHWOERTER = "stichwoerter"
    const val GEPLANT = "geplant"
    const val SIM = "sim"
    const val EIGENE_MELDUNG = "eigene_meldung"

    /** Ausfuehrlicher Fehlertext je nicht gesendeter Nachricht: {"s12": "…", "m7": "…"} */
    const val SENDEFEHLER = "sendefehler"

    val ALLE = listOf(EINSTELLUNGEN, ANGEHEFTET, ARCHIV, PAPIERKORB, NAMEN, ENTWUERFE, STICHWOERTER, GEPLANT, SIM, EIGENE_MELDUNG, SENDEFEHLER)

    private fun prefs(c: Context): SharedPreferences = c.getSharedPreferences("sms_zusatz", Context.MODE_PRIVATE)

    fun lesen(c: Context, schluessel: String): String? = prefs(c).getString(schluessel, null)

    fun alle(c: Context): Map<String, String?> = ALLE.associateWith { lesen(c, it) }

    @Synchronized
    fun setzen(c: Context, schluessel: String, json: String?) {
        prefs(c).edit().apply { if (json == null) remove(schluessel) else putString(schluessel, json) }.commit()
    }

    fun objekt(c: Context, schluessel: String): JSONObject =
        try { JSONObject(lesen(c, schluessel) ?: "{}") } catch (_: Exception) { JSONObject() }

    fun liste(c: Context, schluessel: String): JSONArray =
        try { JSONArray(lesen(c, schluessel) ?: "[]") } catch (_: Exception) { JSONArray() }

    // --- Einstellungen (Standardwerte wie im Fork) ---

    private fun einstellung(c: Context, name: String, standard: Boolean): Boolean =
        objekt(c, EINSTELLUNGEN).optBoolean(name, standard)

    fun zustellberichte(c: Context) = einstellung(c, "zustellberichte", false)
    fun langAlsMms(c: Context) = einstellung(c, "langAlsMms", false)
    fun gruppenMms(c: Context) = einstellung(c, "gruppenMms", true)
    fun einfacheZeichen(c: Context) = einstellung(c, "einfacheZeichen", false)
    fun archivBehalten(c: Context) = einstellung(c, "archivBehalten", false)
    fun unbekannteSperren(c: Context) = einstellung(c, "unbekannteSperren", false)
    fun papierkorbAn(c: Context) = einstellung(c, "papierkorb", false)

    /** 1 = Absender und Text, 2 = nur Absender, 3 = nichts (wie LOCK_SCREEN_* im Fork) */
    fun sperrbildschirm(c: Context): Int = objekt(c, EINSTELLUNGEN).optInt("sperrbildschirm", 1)

    // --- Archiv ---

    fun archiviert(c: Context, threadId: Long): Boolean {
        val a = liste(c, ARCHIV)
        for (i in 0 until a.length()) if (a.optLong(i) == threadId) return true
        return false
    }

    /** Neue Nachricht: aus dem Archiv holen, ausser "archiviert lassen" ist an. */
    @Synchronized
    fun ausArchivBeiNeuem(c: Context, threadId: Long) {
        if (archivBehalten(c) || !archiviert(c, threadId)) return
        val a = liste(c, ARCHIV)
        val neu = JSONArray()
        for (i in 0 until a.length()) if (a.optLong(i) != threadId) neu.put(a.optLong(i))
        setzen(c, ARCHIV, neu.toString())
    }

    fun stichwortGesperrt(c: Context, text: String): Boolean {
        val w = liste(c, STICHWOERTER)
        val klein = text.lowercase()
        for (i in 0 until w.length()) {
            val s = w.optString(i).trim().lowercase()
            if (s.isNotEmpty() && klein.contains(s)) return true
        }
        return false
    }

    fun eigenerName(c: Context, threadId: Long): String? =
        objekt(c, NAMEN).optString(threadId.toString(), "").ifEmpty { null }

    fun simFuer(c: Context, threadId: Long): Int? {
        val o = objekt(c, SIM)
        return if (o.has(threadId.toString())) o.optInt(threadId.toString()) else null
    }

    /** Fehlertext merken (die letzten 100), null = gesendet (Eintrag weg). */
    @Synchronized
    fun sendefehlerSetzen(c: Context, schluessel: String, text: String?) {
        val alt = objekt(c, SENDEFEHLER)
        if (text == null && !alt.has(schluessel)) return
        val neu = JSONObject()
        val namen = alt.keys().asSequence().filter { it != schluessel }.toList().takeLast(99)
        for (k in namen) neu.put(k, alt.optString(k))
        if (text != null) neu.put(schluessel, text)
        setzen(c, SENDEFEHLER, neu.toString())
    }
}
