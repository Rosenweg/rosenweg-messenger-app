// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.StringReader

class XmlSicherungTest {
    private val xml = """<?xml version='1.0' encoding='UTF-8' standalone='yes' ?>
<!--File Created By SMS Backup & Restore-->
<smses count="3" backup_set="x">
  <sms protocol="0" address="+41791112233" date="1733822400000" type="1" subject="null" body="Grüezi &amp; hoi" toa="null" sc_toa="null" service_center="+41794999000" read="1" status="-1" locked="0" date_sent="1733822399000" sub_id="1" readable_date="10.12.2024" contact_name="Anna" />
  <sms protocol="0" address="+41797778899" date="1733822500000" type="2" body="Gesendet" read="1" status="0" locked="0" />
  <mms date="1733822600000" ct_t="application/vnd.wap.multipart.related" msg_box="1" rr="null" sub="null" seen="1" m_type="132" read="1" tr_id="T1" date_sent="1733822600" text_only="0">
    <parts>
      <part seq="-1" ct="application/smil" name="null" chset="null" cd="null" fn="null" cid="&lt;smil&gt;" cl="smil.xml" ctt_s="null" ctt_t="null" text="&lt;smil/&gt;" />
      <part seq="0" ct="image/jpeg" name="bild.jpg" chset="null" cd="null" fn="null" cid="&lt;0&gt;" cl="bild.jpg" ctt_s="null" ctt_t="null" text="null" data="/9j/AA==" />
    </parts>
    <addrs>
      <addr address="+41791112233" type="137" charset="106" />
      <addr address="insert-address-token" type="151" charset="106" />
    </addrs>
  </mms>
</smses>"""

    private fun lesen(sms: Boolean = true, mms: Boolean = true): List<Map<String, Any?>> {
        val l = ArrayList<Map<String, Any?>>()
        val n = XmlSicherung.lesen(StringReader(xml), sms, mms) { l.add(it) }
        assertEquals(l.size, n)
        return l
    }

    @Test
    fun erkennen() {
        assertTrue(XmlSicherung.istXml("﻿  <?xml version='1.0'?><smses/>"))
        assertFalse(XmlSicherung.istXml("[{\"backupType\":\"sms\"}]"))
    }

    @Test
    fun smsWieDerJsonExport() {
        val l = lesen(mms = false)
        assertEquals(2, l.size)
        val a = l[0]
        assertEquals("sms", a["backupType"])
        assertEquals("+41791112233", a["address"])
        assertEquals("Grüezi & hoi", a["body"])
        assertEquals(1733822400000L, a["date"])
        assertEquals(1733822399000L, a["date_sent"])
        assertEquals(1L, a["type"])
        assertEquals(-1L, a["status"])
        assertEquals("+41794999000", a["service_center"])
        assertFalse("\"null\" gilt als leer", a.containsKey("subject"))
        assertEquals(0L, l[1]["date_sent"])
    }

    @Test
    fun mmsMitTeilenUndAdressen() {
        val m = lesen(sms = false).single()
        assertEquals("mms", m["backupType"])
        assertEquals(1733822600L, m["date"])
        assertEquals("Sekunden bleiben Sekunden", 1733822600L, m["date_sent"])
        assertEquals(132L, m["m_type"])
        assertEquals("T1", m["tr_id"])
        assertFalse(m.containsKey("sub"))
        @Suppress("UNCHECKED_CAST")
        val teile = m["parts"] as List<Map<String, Any?>>
        assertEquals(2, teile.size)
        assertEquals("<smil/>", teile[0]["text"])
        assertEquals(-1L, teile[0]["seq"])
        assertEquals("image/jpeg", teile[1]["ct"])
        assertEquals("/9j/AA==", teile[1]["data"])
        assertFalse(teile[1].containsKey("text"))
        @Suppress("UNCHECKED_CAST")
        val adr = m["addresses"] as List<Map<String, Any?>>
        assertEquals(listOf("+41791112233", "insert-address-token"), adr.map { it["address"] })
        assertEquals(137L, adr[0]["type"])
    }

    @Test
    fun keineSicherung() {
        try {
            XmlSicherung.lesen(StringReader("<html><body/></html>")) { }
            fail("ohne <smses> ist es keine Sicherung")
        } catch (_: IllegalArgumentException) {
        }
    }

    @Test
    fun sekunden() {
        assertEquals(1733822600L, XmlSicherung.mmsSekunden(1733822600123L))
        assertEquals(1733822600L, XmlSicherung.mmsSekunden(1733822600L))
    }
}
