// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MeldungAuftraegeTest {
    private fun antwort(s: String, zeit: Long = 1_000L) =
        Auftrag(schluessel = s, art = Auftrag.ANTWORTEN, convId = "bewohner", text = "Hallo", clientMsgId = "c_1_abcdef", zeit = zeit)

    @Test
    fun nehmenGibtJedenAuftragNurEinerEngine() {
        val l = AuftragsListe()
        l.hinzu(antwort("a"))
        assertEquals(listOf("a"), l.nehmen(2_000L).map { it.schluessel })
        // zweite Engine: nichts mehr frei
        assertTrue(l.nehmen(3_000L).isEmpty())
        assertFalse(l.offen(3_000L))
        // verwaist (Engine hat sich nicht gemeldet): wieder frei
        assertEquals(1, l.nehmen(2_000L + AuftragsListe.SPERRE_MS + 1).size)
    }

    @Test
    fun zurueckUndErledigt() {
        val l = AuftragsListe()
        l.hinzu(antwort("a"))
        l.nehmen(2_000L)
        l.zurueck("a")
        assertTrue(l.offen(2_500L))
        assertEquals("a", l.erledigt("a")?.schluessel)
        assertNull(l.erledigt("a"))
        assertTrue(l.liste.isEmpty())
    }

    @Test
    fun alteAuftraegeVerfallen() {
        val l = AuftragsListe()
        l.hinzu(antwort("a", zeit = 0L))
        assertTrue(l.nehmen(AuftragsListe.HOECHSTENS_MS + 1).isEmpty())
        assertTrue(l.liste.isEmpty())
    }

    @Test
    fun gelesenNurEinmalJeChatVerlaufLetzterKnopfGilt() {
        val l = AuftragsListe()
        l.hinzu(Auftrag(schluessel = "g1", art = Auftrag.GELESEN, convId = "x", zeit = 1L))
        l.hinzu(Auftrag(schluessel = "g2", art = Auftrag.GELESEN, convId = "x", zeit = 1L))
        l.hinzu(Auftrag(schluessel = "v1", art = Auftrag.VERLAUF, anfrage = "q", ok = true, zeit = 1L))
        l.hinzu(Auftrag(schluessel = "v2", art = Auftrag.VERLAUF, anfrage = "q", ok = false, zeit = 1L))
        assertEquals(listOf("g1", "v2"), l.liste.map { it.schluessel })
    }

    @Test
    fun clientMsgIdWieDart() {
        assertTrue(Regex("^c_1700000000000_[0-9a-z]{6}$").matches(Kennung.clientMsgId(1_700_000_000_000L)))
        assertEquals(16, Kennung.schluessel().length)
    }

    @Test
    fun verlaufEntscheidNurWennAllesPasst() {
        val ja = ChatMeldungen.AKTION_BESTAETIGEN
        val nein = ChatMeldungen.AKTION_ABLEHNEN
        assertEquals("q1" to true, ChatAktion.verlaufEntscheid(ja, "rosenweg", "verlauf", listOf("q1", "confirm"), "q1"))
        assertEquals("q1" to false, ChatAktion.verlaufEntscheid(nein, "rosenweg", "verlauf", listOf("q1", "deny"), "q1"))
        // Knopf und URI passen nicht zusammen
        assertNull(ChatAktion.verlaufEntscheid(ja, "rosenweg", "verlauf", listOf("q1", "deny"), "q1"))
        // andere Anfrage im Extra
        assertNull(ChatAktion.verlaufEntscheid(ja, "rosenweg", "verlauf", listOf("q1", "confirm"), "q2"))
        assertNull(ChatAktion.verlaufEntscheid(ja, "https", "verlauf", listOf("q1", "confirm"), "q1"))
        assertNull(ChatAktion.verlaufEntscheid("x", "rosenweg", "verlauf", listOf("q1", "confirm"), "q1"))
        assertNull(ChatAktion.verlaufEntscheid(ja, "rosenweg", "verlauf", null, "q1"))
    }
}
