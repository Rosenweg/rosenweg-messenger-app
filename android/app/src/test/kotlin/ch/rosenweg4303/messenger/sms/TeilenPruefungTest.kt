// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TeilenPruefungTest {
    private val paket = "ch.rosenweg4303.messages" // applicationId (namespace ist ch.rosenweg4303.messenger)

    @Test
    fun fileAbgelehnt() {
        assertFalse(TeilenPruefung.erlaubt("file", null, paket, true))
        assertFalse(TeilenPruefung.erlaubt("FILE", "", paket, true))
    }

    @Test
    fun eigeneAuthorityAbgelehnt() {
        assertFalse(TeilenPruefung.erlaubt("content", paket, paket, true))
        assertFalse(TeilenPruefung.erlaubt("content", "$paket.MmsFileProvider", paket, true))
        assertFalse(TeilenPruefung.erlaubt("content", "$paket.flutter.image_provider", paket, true))
        assertFalse(TeilenPruefung.erlaubt("content", "0@$paket.provider", paket, true))
    }

    @Test
    fun telefonieAbgelehnt() {
        for (a in listOf("mms", "sms", "mms-sms", "com.android.contacts", "call_log", "com.android.blockednumber", "telephony")) assertFalse(TeilenPruefung.erlaubt("content", a, paket, true))
    }

    @Test
    fun ohneFreigabeAbgelehnt() {
        assertFalse(TeilenPruefung.erlaubt("content", "com.android.providers.media.documents", paket, false))
    }

    @Test
    fun fremdeFreigegebeneDateiErlaubt() {
        assertTrue(TeilenPruefung.erlaubt("content", "com.android.providers.media.documents", paket, true))
        assertTrue(TeilenPruefung.erlaubt("content", "media", paket, true))
    }
}
