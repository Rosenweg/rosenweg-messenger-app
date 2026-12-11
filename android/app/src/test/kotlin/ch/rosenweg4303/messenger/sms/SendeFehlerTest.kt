// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.Activity
import android.telephony.SmsManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SendeFehlerTest {
    @Test
    fun gesendetHatKeinenText() {
        assertNull(SendeFehler.sms(Activity.RESULT_OK))
        assertNull(SendeFehler.mms(Activity.RESULT_OK, 200))
    }

    @Test
    fun smsMitCode() {
        assertEquals("Nicht gesendet: Mobilfunk ist ausgeschaltet (Flugmodus?) (S2)", SendeFehler.sms(SmsManager.RESULT_ERROR_RADIO_OFF))
        assertEquals("Nicht gesendet: kein Mobilfunknetz (S4/38)", SendeFehler.sms(SmsManager.RESULT_ERROR_NO_SERVICE, 38))
        assertEquals("Nicht gesendet. Nach dem Anruf nochmals versuchen (S${SmsManager.RESULT_RIL_BLOCKED_DUE_TO_CALL})",
            SendeFehler.sms(SmsManager.RESULT_RIL_BLOCKED_DUE_TO_CALL))
    }

    @Test
    fun unbekannterCodeUndOhneStandardSim() {
        assertEquals("Nicht gesendet (S9999)", SendeFehler.sms(9999))
        assertEquals("Nicht gesendet: SIM für Nachrichten wählen (S1)", SendeFehler.sms(SmsManager.RESULT_ERROR_GENERIC_FAILURE, ohneStandard = true))
    }

    @Test
    fun mmsMitHttp() {
        assertEquals("Nicht gesendet: keine Datenverbindung (M8)", SendeFehler.mms(SmsManager.MMS_ERROR_NO_DATA_NETWORK))
        assertEquals("Nicht gesendet: Anfrage beim Anbieter fehlgeschlagen (M4/500)", SendeFehler.mms(SmsManager.MMS_ERROR_HTTP_FAILURE, 500))
    }
}
