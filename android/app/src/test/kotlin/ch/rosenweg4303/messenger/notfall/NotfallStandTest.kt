// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NotfallStandTest {
    private val k = setOf("c:nf1", "s:9001")
    private val p = NotfallPruefung("notfall", 1_000L, k, frist = 7_000L)

    private fun darf(
        offenConv: String? = "notfall", offenStart: Long = 1_000L, offenSchluessel: Set<String> = k,
        laufend: NotfallPruefung? = p, convId: String = "notfall", start: Long = 1_000L,
        schluessel: Set<String> = k, bestaetigt: Set<String> = k, jetzt: Long = 5_000L,
    ) = NotfallStand.darfStillen(offenConv, offenStart, offenSchluessel, laufend, convId, start, schluessel, bestaetigt, jetzt)

    @Test
    fun passendeAntwortStillt() = assertTrue(darf())

    @Test
    fun neuerAlarmNichtStillen() {
        assertFalse(darf(offenStart = 2_000L))
        assertFalse(darf(start = 2_000L))
        assertFalse(darf(offenConv = null))
        assertFalse(darf(offenConv = "bewohner"))
    }

    @Test
    fun weitereSchluesselNichtStillen() {
        assertFalse(darf(offenSchluessel = k + "c:nf2"))
        assertFalse(darf(offenSchluessel = k + "c:nf2", bestaetigt = k))
    }

    @Test
    fun nichtAlleBestaetigtNichtStillen() {
        assertFalse(darf(bestaetigt = setOf("c:nf1")))
        assertFalse(darf(bestaetigt = emptySet()))
    }

    @Test
    fun antwortZuAndererAbfrageNichtStillen() {
        assertFalse(darf(schluessel = setOf("c:nf1")))
        assertFalse(darf(laufend = null))
    }

    @Test
    fun verspaeteteAntwortNichtStillen() = assertFalse(darf(jetzt = 7_001L))

    @Test
    fun nullIstNieEinTreffer() {
        val n = setOf("c:null")
        assertFalse(darf(offenSchluessel = n, laufend = p.copy(schluessel = n), schluessel = n, bestaetigt = n))
        assertFalse(darf(offenSchluessel = emptySet(), laufend = p.copy(schluessel = emptySet()), schluessel = emptySet(), bestaetigt = emptySet()))
        assertFalse(NotfallStand.gueltig("c:"))
        assertFalse(NotfallStand.gueltig("s:abc"))
        assertTrue(NotfallStand.gueltig("s:42"))
    }
}
