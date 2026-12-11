// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.abmeldung

import android.content.pm.PermissionInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class SelbstLoeschenTest {
    @Test
    fun ohneFertigesLoeschenKeineBestaetigung() {
        assertEquals(mapOf("ok" to false), SelbstLoeschen.bestaetigung(0L))
        // nie "ok" ohne Zeit (Rosenweg Geraet vergleicht sie mit seinem Abmelde-Zeitpunkt)
        assertFalse(SelbstLoeschen.bestaetigung(0L).containsKey("zeit"))
    }

    @Test
    fun nachLoeschenOkMitZeit() =
        assertEquals(mapOf("ok" to true, "zeit" to 1_700_000_000_000L), SelbstLoeschen.bestaetigung(1_700_000_000_000L))

    @Test
    fun vertragWieRosenwegGeraet() {
        // applicationId der App ist ch.rosenweg4303.messages (ersetzt die alte App), namespace bleibt messenger
        assertEquals("ch.rosenweg4303.messages", ch.rosenweg4303.messenger.BuildConfig.APPLICATION_ID)
        assertEquals("ch.rosenweg4303.messages.rosenweg.loeschen", SelbstLoeschen.AUTHORITY)
        assertEquals("ch.rosenweg4303.ABGEMELDET", SelbstLoeschen.AKTION)
        assertEquals("gewischt", SelbstLoeschen.METHODE)
        assertEquals("ch.rosenweg4303.permission.ANLAGE", SelbstLoeschen.ANLAGE)
    }

    @Test
    fun personenDatenWerdenGeloescht() {
        // Schluesselbund-Inhalt (Anmeldung, Schluessel), Notfall, Auftraege, Zustellweg, Meldungen
        for (n in listOf("FlutterSecureStorage", "rosenweg_notfall", "messenger_dienst", "rosenweg_zustellweg",
                "sms_zusatz", "scheduled_notifications", "rosenweg_meldung_auftraege")) {
            assertFalse(n, SelbstLoeschen.prefsBehalten(n))
        }
    }

    @Test
    fun technischeZustaendeBleiben() {
        assertTrue(SelbstLoeschen.prefsBehalten("FlutterSecureKeyStorage"))
        assertTrue(SelbstLoeschen.prefsBehalten("FlutterSecureKeyStorage:rosenweg"))
        assertTrue(SelbstLoeschen.prefsBehalten("com.google.android.gms.appid"))
        assertTrue(SelbstLoeschen.dateiBehalten("PersistedInstallation.W0RFRkFVTFRd+MToxMjM.json"))
        assertTrue(SelbstLoeschen.dateiBehalten("com.android.skia.shaders_cache"))
        assertFalse(SelbstLoeschen.dateiBehalten("messenger"))
        assertFalse(SelbstLoeschen.dateiBehalten("einstellungen.json"))
    }

    @Test
    fun rechtNurVonRosenwegGeraet() {
        val sig = PermissionInfo.PROTECTION_SIGNATURE
        val g = "ch.rosenweg4303.telefon"
        assertEquals(g, SelbstLoeschen.GERAET_PAKET)
        assertTrue(SelbstLoeschen.rechtPasst(g, g, sig, gleicheSignatur = true))
        // kein Rosenweg Geraet (privates Telefon)
        assertFalse(SelbstLoeschen.rechtPasst(null, "fremd.app", sig, true))
        // falsches Paket: fremde App bietet Provider und Recht selbst an
        assertFalse(SelbstLoeschen.rechtPasst("fremd.app", "fremd.app", sig, true))
        // Recht von einer fremden App angelegt
        assertFalse(SelbstLoeschen.rechtPasst(g, "fremd.app", sig, true))
        // falsche Signatur: Paketname von Geraet, aber nicht der Rosenweg-Schluessel
        assertFalse(SelbstLoeschen.rechtPasst(g, g, sig, gleicheSignatur = false))
        // Recht ohne Signatur-Schutz
        assertFalse(SelbstLoeschen.rechtPasst(g, g, PermissionInfo.PROTECTION_NORMAL, true))
    }

    @Test
    fun leerenLoeschtAllesAusserAusnahmen() {
        val d = Files.createTempDirectory("selbst").toFile()
        try {
            File(d, "messenger").mkdirs()
            File(d, "messenger/index").writeText("{\"person\":\"u1\"}")
            File(d, "einstellungen.json").writeText("{}")
            File(d, "PersistedInstallation.x.json").writeText("{}")
            assertTrue(SelbstLoeschen.leeren(d))
            assertEquals(listOf("PersistedInstallation.x.json"), d.list()!!.toList())
            assertTrue(SelbstLoeschen.leeren(File(d, "gibt-es-nicht")))
            assertTrue(SelbstLoeschen.leeren(null))
        } finally {
            d.deleteRecursively()
        }
    }

    @Test
    fun leerenMeldetReste() {
        val d = Files.createTempDirectory("selbst").toFile()
        val gesperrt = File(d, "gesperrt")
        try {
            gesperrt.mkdirs()
            File(gesperrt, "nachricht").writeText("geheim")
            // Ordner ohne Schreibrecht: der Inhalt laesst sich nicht loeschen
            gesperrt.setWritable(false)
            if (File(gesperrt, "probe").let { runCatching { it.createNewFile() }.getOrDefault(false) }) return // root: keine Sperre moeglich
            assertFalse(SelbstLoeschen.leeren(d))
        } finally {
            gesperrt.setWritable(true)
            d.deleteRecursively()
        }
    }
}
