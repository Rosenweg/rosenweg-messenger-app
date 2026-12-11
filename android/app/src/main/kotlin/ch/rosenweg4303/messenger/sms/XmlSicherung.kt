// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import java.io.Reader
import javax.xml.parsers.SAXParserFactory
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler

/**
 * Sicherung von "SMS Backup & Restore" (XML) lesen, wie importXml in
 * helpers/MessagesImporter.kt des Forks – hier zusaetzlich mit MMS:
 *
 * ```
 * <smses count="2">
 *   <sms address="+41…" date="1733822400000" type="1" body="Hallo" read="1" status="-1" … />
 *   <mms date="1733822400000" msg_box="1" m_type="132" …>
 *     <parts><part seq="0" ct="image/jpeg" name="a.jpg" data="(Base64)" … /></parts>
 *     <addrs><addr address="+41…" type="137" charset="106" /></addrs>
 *   </mms>
 * </smses>
 * ```
 *
 * Jede Nachricht kommt als Map im Format des JSON-Exports (Fossify Messages,
 * siehe [SmsLeser.exportieren]) an [f], damit dasselbe Einlesen greift. Der
 * Text "null" gilt wie in der Sicherung als leer. Gelesen wird stueckweise
 * (SAX), grosse Sicherungen passen so in den Speicher.
 */
object XmlSicherung {
    /** Erkennen am Anfang (JSON beginnt mit "["). */
    fun istXml(text: String): Boolean = text.trimStart('﻿', ' ', '\n', '\r', '\t').startsWith("<")

    private val SMS_FELDER = listOf("address", "body", "protocol", "service_center", "subject")
    private val SMS_ZAHLEN = listOf("date", "date_sent", "locked", "read", "status", "type", "sub_id")
    private val MMS_FELDER = listOf("ct_t", "sub", "tr_id", "creator", "st", "sub_cs")
    private val MMS_ZAHLEN = listOf("d_rpt", "locked", "m_type", "msg_box", "read", "rr", "seen", "text_only", "sub_id")
    private val TEIL_FELDER = listOf("cd", "chset", "cid", "cl", "ct", "ctt_s", "ctt_t", "fn", "name", "text", "data")

    private fun Attributes.wert(n: String): String? = getValue(n)?.takeUnless { it == "null" }
    private fun Attributes.zahl(n: String): Long? = wert(n)?.trim()?.toLongOrNull()

    /**
     * Die MMS-Zeit steht in der Sicherung in Millisekunden, im SMS-Speicher von
     * Android (und im JSON-Export) in Sekunden.
     */
    fun mmsSekunden(z: Long): Long = if (z > 100_000_000_000L) z / 1000 else z

    /** Liest alle Nachrichten; [sms]/[mms]: welche Arten. Gibt die Zahl der gelesenen zurueck. */
    fun lesen(eingabe: Reader, sms: Boolean = true, mms: Boolean = true, f: (Map<String, Any?>) -> Unit): Int {
        var n = 0
        var wurzel = false
        var mmsMap: MutableMap<String, Any?>? = null
        var teile: MutableList<Map<String, Any?>>? = null
        var adressen: MutableList<Map<String, Any?>>? = null
        val handler = object : DefaultHandler() {
            override fun startElement(uri: String?, localName: String?, qName: String, a: Attributes) {
                when (qName) {
                    "smses" -> wurzel = true
                    "sms" -> if (sms && wurzel) {
                        val m = LinkedHashMap<String, Any?>()
                        m["backupType"] = "sms"
                        for (k in SMS_FELDER) a.wert(k)?.let { m[k] = it }
                        for (k in SMS_ZAHLEN) a.zahl(k)?.let { m[k] = it }
                        if (!m.containsKey("date_sent")) m["date_sent"] = 0L
                        f(m)
                        n++
                    }
                    "mms" -> if (mms && wurzel) {
                        val m = LinkedHashMap<String, Any?>()
                        m["backupType"] = "mms"
                        for (k in MMS_FELDER) a.wert(k)?.let { m[k] = it }
                        for (k in MMS_ZAHLEN) a.zahl(k)?.let { m[k] = it }
                        m["date"] = mmsSekunden(a.zahl("date") ?: 0L)
                        m["date_sent"] = mmsSekunden(a.zahl("date_sent") ?: 0L)
                        teile = ArrayList()
                        adressen = ArrayList()
                        mmsMap = m
                    }
                    "part" -> teile?.let { l ->
                        val p = LinkedHashMap<String, Any?>()
                        for (k in TEIL_FELDER) a.wert(k)?.let { p[k] = it }
                        p["seq"] = a.zahl("seq") ?: 0L
                        l.add(p)
                    }
                    "addr" -> adressen?.let { l ->
                        val x = a.wert("address") ?: return@let
                        l.add(mapOf("address" to x, "type" to (a.zahl("type") ?: 0L), "charset" to (a.zahl("charset") ?: 106L)))
                    }
                }
            }

            override fun endElement(uri: String?, localName: String?, qName: String) {
                if (qName == "mms") {
                    val m = mmsMap ?: return
                    m["parts"] = teile ?: emptyList<Any>()
                    m["addresses"] = adressen ?: emptyList<Any>()
                    mmsMap = null
                    teile = null
                    adressen = null
                    f(m)
                    n++
                }
            }
        }
        val fabrik = SAXParserFactory.newInstance()
        fabrik.isNamespaceAware = false
        // Sicherheit: keine externen Entitaeten (XXE) aus einer fremden Datei laden
        try {
            fabrik.setFeature("http://xml.org/sax/features/external-general-entities", false)
            fabrik.setFeature("http://xml.org/sax/features/external-parameter-entities", false)
        } catch (_: Exception) {
        }
        fabrik.newSAXParser().parse(InputSource(eingabe), handler)
        require(wurzel) { "Keine Sicherung von SMS Backup & Restore (<smses> fehlt)" }
        return n
    }
}
