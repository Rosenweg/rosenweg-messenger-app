// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.Activity
import android.telephony.SmsManager

/**
 * Ausfuehrliche Fehlertexte beim Senden wie messaging/SendingErrors.kt des
 * Forks: aus dem Ergebnis des Systems (SmsManager.RESULT_*, MMS_ERROR_*) ein
 * Satz, der sagt, was zu tun ist, dahinter der Code fuer die Fehlersuche
 * ("(S8)", "(S8/42)", "(M4/500)"). null = gesendet.
 */
object SendeFehler {
    /** Extra "errorCode" der SMS-Sendebestaetigung fehlt. */
    const val KEIN_CODE = -1

    private const val NICHT_GESENDET = "Nicht gesendet"
    private const val SPAETER = "Nicht gesendet. Später nochmals versuchen"
    private const val SIM_FEHLT = "Nicht gesendet: SIM nicht verfügbar"
    private const val SIM_WAEHLEN = "Nicht gesendet: SIM für Nachrichten wählen"

    @Suppress("CyclomaticComplexMethod")
    fun sms(resultCode: Int, fehlerCode: Int = KEIN_CODE, ohneStandard: Boolean = false): String? {
        if (resultCode == Activity.RESULT_OK) return null
        val text = if (ohneStandard) SIM_WAEHLEN else when (resultCode) {
            SmsManager.RESULT_ERROR_RADIO_OFF -> "Nicht gesendet: Mobilfunk ist ausgeschaltet (Flugmodus?)"
            SmsManager.RESULT_ERROR_NO_SERVICE,
            SmsManager.RESULT_RIL_NO_NETWORK_FOUND -> "Nicht gesendet: kein Mobilfunknetz"
            SmsManager.RESULT_RADIO_NOT_AVAILABLE,
            SmsManager.RESULT_RIL_RADIO_NOT_AVAILABLE -> "Nicht gesendet: Mobilfunk nicht verfügbar"
            SmsManager.RESULT_ERROR_NULL_PDU,
            SmsManager.RESULT_ENCODING_ERROR,
            SmsManager.RESULT_RIL_ENCODING_ERR -> "Nicht gesendet: Text liess sich nicht verarbeiten"
            SmsManager.RESULT_ERROR_LIMIT_EXCEEDED,
            SmsManager.RESULT_RIL_REQUEST_RATE_LIMITED -> "Nicht gesendet: Sendegrenze erreicht"
            SmsManager.RESULT_ERROR_FDN_CHECK_FAILURE -> "Nicht gesendet: von der Rufnummernbeschränkung (FDN) gesperrt"
            SmsManager.RESULT_ERROR_SHORT_CODE_NOT_ALLOWED,
            SmsManager.RESULT_ERROR_SHORT_CODE_NEVER_ALLOWED -> "Nicht gesendet. Zugriff auf Premium-SMS prüfen"
            SmsManager.RESULT_NETWORK_REJECT,
            SmsManager.RESULT_RIL_NETWORK_REJECT -> "Nicht gesendet: vom Netz abgelehnt"
            SmsManager.RESULT_INVALID_ARGUMENTS,
            SmsManager.RESULT_RIL_INVALID_ARGUMENTS -> "Nicht gesendet: ungültige Sendeangaben"
            SmsManager.RESULT_INVALID_STATE,
            SmsManager.RESULT_RIL_INVALID_STATE,
            SmsManager.RESULT_RIL_INVALID_MODEM_STATE -> "Nicht gesendet: Telefon ist noch nicht bereit"
            SmsManager.RESULT_NO_MEMORY,
            SmsManager.RESULT_RIL_NO_MEMORY -> "Nicht gesendet: zu wenig Speicher"
            SmsManager.RESULT_INVALID_SMS_FORMAT,
            SmsManager.RESULT_RIL_INVALID_SMS_FORMAT -> "Nicht gesendet: Fehler im Format der Nachricht"
            SmsManager.RESULT_SYSTEM_ERROR,
            SmsManager.RESULT_INTERNAL_ERROR,
            SmsManager.RESULT_REMOTE_EXCEPTION,
            SmsManager.RESULT_RIL_SYSTEM_ERR,
            SmsManager.RESULT_RIL_INTERNAL_ERR -> "Nicht gesendet: Fehler im Telefondienst"
            SmsManager.RESULT_MODEM_ERROR,
            SmsManager.RESULT_RIL_MODEM_ERR -> "Nicht gesendet: Fehler der Mobilfunkverbindung"
            SmsManager.RESULT_NETWORK_ERROR,
            SmsManager.RESULT_RIL_NETWORK_ERR -> "Nicht gesendet: Netzfehler"
            SmsManager.RESULT_INVALID_SMSC_ADDRESS,
            SmsManager.RESULT_RIL_INVALID_SMSC_ADDRESS -> "Nicht gesendet. Nummer der SMS-Zentrale prüfen"
            SmsManager.RESULT_OPERATION_NOT_ALLOWED,
            SmsManager.RESULT_RIL_OPERATION_NOT_ALLOWED -> "Nicht gesendet: Senden ist nicht erlaubt"
            SmsManager.RESULT_NO_RESOURCES,
            SmsManager.RESULT_RIL_NO_RESOURCES,
            SmsManager.RESULT_SMS_SEND_RETRY_FAILED,
            SmsManager.RESULT_RIL_SMS_SEND_FAIL_RETRY -> SPAETER
            SmsManager.RESULT_CANCELLED,
            SmsManager.RESULT_RIL_CANCELLED,
            SmsManager.RESULT_UNEXPECTED_EVENT_STOP_SENDING -> "Senden abgebrochen"
            SmsManager.RESULT_REQUEST_NOT_SUPPORTED,
            SmsManager.RESULT_RIL_REQUEST_NOT_SUPPORTED -> "Nicht gesendet: diese Art zu senden geht hier nicht"
            SmsManager.RESULT_NO_BLUETOOTH_SERVICE,
            SmsManager.RESULT_INVALID_BLUETOOTH_ADDRESS,
            SmsManager.RESULT_BLUETOOTH_DISCONNECTED -> "Nicht gesendet: Bluetooth-Fehler"
            SmsManager.RESULT_SMS_BLOCKED_DURING_EMERGENCY -> "Nicht gesendet: Notfallmodus ist aktiv"
            SmsManager.RESULT_NO_DEFAULT_SMS_APP -> SIM_WAEHLEN
            SmsManager.RESULT_USER_NOT_ALLOWED -> "Nicht gesendet: dieses Benutzerkonto darf keine Nachrichten senden"
            SmsManager.RESULT_RIL_NETWORK_NOT_READY -> "Nicht gesendet: Netz noch nicht bereit"
            SmsManager.RESULT_RIL_SIM_ABSENT -> "Nicht gesendet: keine SIM gefunden"
            SmsManager.RESULT_RIL_NO_SUBSCRIPTION,
            SmsManager.RESULT_RIL_SUBSCRIPTION_NOT_AVAILABLE -> SIM_FEHLT
            SmsManager.RESULT_RIL_SIMULTANEOUS_SMS_AND_CALL_NOT_ALLOWED,
            SmsManager.RESULT_RIL_BLOCKED_DUE_TO_CALL -> "Nicht gesendet. Nach dem Anruf nochmals versuchen"
            SmsManager.RESULT_RIL_ACCESS_BARRED -> "Nicht gesendet: Zugang zum Netz gesperrt"
            else -> NICHT_GESENDET
        }
        return if (fehlerCode == KEIN_CODE) "$text (S$resultCode)" else "$text (S$resultCode/$fehlerCode)"
    }

    fun mms(resultCode: Int, httpStatus: Int = 0): String? {
        if (resultCode == Activity.RESULT_OK) return null
        val text = when (resultCode) {
            SmsManager.MMS_ERROR_INVALID_APN -> "Nicht gesendet. APN-Einstellungen prüfen"
            SmsManager.MMS_ERROR_UNABLE_CONNECT_MMS -> "Nicht gesendet: Anbieter nicht erreichbar"
            SmsManager.MMS_ERROR_HTTP_FAILURE -> "Nicht gesendet: Anfrage beim Anbieter fehlgeschlagen"
            SmsManager.MMS_ERROR_IO_ERROR -> "Nicht gesendet: Inhalt nicht lesbar"
            SmsManager.MMS_ERROR_RETRY -> SPAETER
            SmsManager.MMS_ERROR_CONFIGURATION_ERROR -> "Nicht gesendet: Einstellungen des Anbieters fehlen"
            SmsManager.MMS_ERROR_NO_DATA_NETWORK -> "Nicht gesendet: keine Datenverbindung"
            SmsManager.MMS_ERROR_INVALID_SUBSCRIPTION_ID -> SIM_FEHLT
            SmsManager.RESULT_NO_DEFAULT_SMS_APP -> SIM_WAEHLEN
            SmsManager.MMS_ERROR_INACTIVE_SUBSCRIPTION -> "Nicht gesendet: SIM ist nicht aktiv"
            SmsManager.MMS_ERROR_DATA_DISABLED -> "Nicht gesendet. Mobile Daten einschalten"
            SmsManager.MMS_ERROR_MMS_DISABLED_BY_CARRIER -> "Nicht gesendet: der Anbieter erlaubt keine MMS"
            else -> NICHT_GESENDET
        }
        return if (httpStatus == 0) "$text (M$resultCode)" else "$text (M$resultCode/$httpStatus)"
    }
}
