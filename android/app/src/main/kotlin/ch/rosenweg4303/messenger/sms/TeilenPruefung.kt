// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

/**
 * Geteilte Dateien (ACTION_SEND/SEND_MULTIPLE, EXTRA_STREAM) gehen als
 * Anhang hinaus. Eine fremde App darf uns damit nicht unsere eigenen Daten
 * unterschieben (file:// in den App-Ordner, content:// eigener Provider oder
 * des SMS-Speichers, den nur wir als Standard-SMS-App lesen duerfen).
 *
 * Erlaubt: nur content://, nicht die eigene Kennung (auch nicht deren
 * Provider wie <paket>.MmsFileProvider), nicht SMS-, Kontakt- und andere
 * Systemspeicher ([GESPERRT]), und nur mit Lesefreigabe des Absenders
 * (FLAG_GRANT_READ_URI_PERMISSION im Intent; ohne echte Berechtigung kann der
 * Absender sie nicht setzen).
 */
object TeilenPruefung {
    /** Systemspeicher, die wir als SMS-App/mit Kontakt-Recht lesen duerfen - nie als Anhang. */
    private val GESPERRT = setOf(
        "mms", "sms", "mms-sms", "telephony", "icc", "com.android.contacts", "contacts", "call_log",
        "com.android.blockednumber", "com.android.voicemail", "com.android.calendar", "settings",
        "user_dictionary", "downloads",
    )

    fun erlaubt(schema: String?, authority: String?, paket: String, freigegeben: Boolean): Boolean {
        if (schema?.lowercase() != "content") return false
        val a = authority?.lowercase()?.substringAfterLast('@') ?: return false
        if (a.isEmpty() || a in GESPERRT) return false
        if (a == paket.lowercase() || a.startsWith(paket.lowercase() + ".") || a.startsWith(paket.lowercase())) return false
        return freigegeben
    }
}
