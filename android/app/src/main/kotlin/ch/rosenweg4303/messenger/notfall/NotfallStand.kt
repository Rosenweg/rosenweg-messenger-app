// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

/**
 * Abfrage "habe ich bestaetigt?" beim Server vor einer Wiederholung des Alarms
 * ([NotfallAlarm.wiederhole], [NotfallKanal.standPruefen]). Ohne Android, fuer Unit-Tests.
 *
 * Die Antwort ([NotfallAlarm.standErledigt]) darf den Alarm nur stillen, wenn sie genau zu
 * dieser Abfrage und zum noch offenen Alarm passt. Im Zweifel klingelt er weiter.
 */
data class NotfallPruefung(
    val convId: String,
    /** [NotfallAlarm.Offen.start] beim Fragen: ein neuer Alarm hat einen anderen */
    val start: Long,
    /** alle Schluessel des Alarms beim Fragen ("c:<clientMsgId>", "s:<serverId>") */
    val schluessel: Set<String>,
    /** spaetere Antworten gelten nicht (ms seit 1970) */
    val frist: Long,
)

object NotfallStand {
    /** Nur echte Kennungen: "c:" bzw. "s:" mit Inhalt (kein "c:null", nichts Leeres). */
    fun gueltig(s: String): Boolean =
        (s.startsWith("c:") && s.length > 2 && s != "c:null") || (s.startsWith("s:") && s.substring(2).toLongOrNull() != null)

    /**
     * Darf die Antwort den Alarm stillen? Alle Bedingungen muessen gelten:
     * eine Abfrage laeuft und ist nicht abgelaufen, Gespraech und start stimmen mit Abfrage und
     * offenem Alarm ueberein, die Antwort nennt genau die gefragten Schluessel, der Alarm hat
     * seither keine weiteren bekommen, und jeder Schluessel des Alarms ist bestaetigt.
     */
    fun darfStillen(
        offenConv: String?, offenStart: Long, offenSchluessel: Set<String>,
        laufend: NotfallPruefung?,
        convId: String, start: Long, schluessel: Set<String>, bestaetigt: Set<String>,
        jetzt: Long,
    ): Boolean {
        val p = laufend ?: return false
        if (offenConv == null || jetzt > p.frist) return false
        if (convId != p.convId || convId != offenConv) return false
        if (start != p.start || start != offenStart) return false
        if (schluessel != p.schluessel) return false
        if (offenSchluessel.isEmpty() || !p.schluessel.containsAll(offenSchluessel)) return false // gewachsen
        if (!offenSchluessel.all { gueltig(it) }) return false
        return bestaetigt.containsAll(offenSchluessel)
    }
}
