// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.provider.BlockedNumberContract
import android.provider.ContactsContract
import android.provider.Telephony.Mms
import android.provider.Telephony.MmsSms
import android.provider.Telephony.Sms
import android.provider.Telephony.Threads
import android.telephony.PhoneNumberUtils
import android.telephony.SubscriptionManager
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

/**
 * Liest und schreibt den SMS-Speicher von Android (Telephony-Provider) wie
 * Context.kt/MessagesReader.kt des Forks. Alles liefert einfache Maps/Listen
 * fuer den Kanal (StandardMessageCodec).
 */
class SmsLeser(private val c: Context) {
    private val cr = c.contentResolver
    private val namen = HashMap<String, String?>()

    private fun Cursor.s(n: String): String? = getColumnIndex(n).let { if (it < 0) null else getString(it) }
    private fun Cursor.l(n: String): Long = getColumnIndex(n).let { if (it < 0) 0L else getLong(it) }
    private fun Cursor.i(n: String): Int = getColumnIndex(n).let { if (it < 0) 0 else getInt(it) }

    private fun darf(recht: String) = c.checkSelfPermission(recht) == PackageManager.PERMISSION_GRANTED

    private inline fun abfragen(
        uri: Uri,
        projection: Array<String>?,
        sel: String? = null,
        args: Array<String>? = null,
        sort: String? = null,
        f: (Cursor) -> Unit,
    ) {
        try {
            cr.query(uri, projection, sel, args, sort)?.use { k -> while (k.moveToNext()) f(k) }
        } catch (_: Exception) {
        }
    }

    // --- Namen aus den Kontakten ---

    fun name(nummer: String): String? {
        if (nummer.isBlank() || !darf(Manifest.permission.READ_CONTACTS)) return null
        return namen.getOrPut(nummer) {
            var n: String? = null
            abfragen(
                Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(nummer)),
                arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME),
            ) { if (n == null) n = it.s(ContactsContract.PhoneLookup.DISPLAY_NAME) }
            n
        }
    }

    /** Kontaktfoto (Vorschaubild) zu einer Nummer; null = keins oder keine Kontakte. */
    fun foto(nummer: String): ByteArray? {
        if (nummer.isBlank() || !darf(Manifest.permission.READ_CONTACTS)) return null
        var u: String? = null
        abfragen(
            Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(nummer)),
            arrayOf(ContactsContract.PhoneLookup.PHOTO_THUMBNAIL_URI),
        ) { if (u == null) u = it.s(ContactsContract.PhoneLookup.PHOTO_THUMBNAIL_URI) }
        val q = u ?: return null
        return try {
            cr.openInputStream(Uri.parse(q))?.use { it.readBytes() }
        } catch (_: Exception) {
            null
        }
    }

    /** Kontaktfoto als Bild fuer Meldungen. */
    fun fotoBild(nummer: String): android.graphics.Bitmap? =
        foto(nummer)?.let { b -> android.graphics.BitmapFactory.decodeByteArray(b, 0, b.size) }

    fun kontakte(): List<Map<String, Any?>> {
        if (!darf(Manifest.permission.READ_CONTACTS)) return emptyList()
        val m = LinkedHashMap<String, MutableList<String>>()
        abfragen(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER),
            sort = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} COLLATE NOCASE ASC",
        ) {
            val name = it.s(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME) ?: return@abfragen
            val nr = it.s(ContactsContract.CommonDataKinds.Phone.NUMBER) ?: return@abfragen
            val l = m.getOrPut(name) { ArrayList() }
            if (l.none { x -> PhoneNumberUtils.compare(x, nr) }) l.add(nr)
        }
        return m.map { (n, l) -> mapOf("name" to n, "nummern" to l) }
    }

    // --- Gespraeche ---

    private fun adressen(recipientIds: String?): List<String> {
        val ids = recipientIds?.split(" ")?.filter { it.isNotBlank() && it.all(Char::isDigit) } ?: return emptyList()
        val l = ArrayList<String>()
        for (id in ids) {
            abfragen(Uri.parse("content://mms-sms/canonical-address/$id"), arrayOf(Mms.Addr.ADDRESS)) {
                it.s(Mms.Addr.ADDRESS)?.let { a -> l.add(a) }
            }
        }
        return l
    }

    private fun ungelesenJeThread(): Map<Long, Int> {
        val m = HashMap<Long, Int>()
        abfragen(Sms.CONTENT_URI, arrayOf(Sms.THREAD_ID), "${Sms.READ} = 0 AND ${Sms.TYPE} = ${Sms.MESSAGE_TYPE_INBOX}") {
            val t = it.l(Sms.THREAD_ID); m[t] = (m[t] ?: 0) + 1
        }
        abfragen(Mms.CONTENT_URI, arrayOf(Mms.THREAD_ID), "${Mms.READ} = 0 AND ${Mms.MESSAGE_BOX} = ${Mms.MESSAGE_BOX_INBOX}") {
            val t = it.l(Mms.THREAD_ID); m[t] = (m[t] ?: 0) + 1
        }
        return m
    }

    fun gespraeche(nurThread: Long? = null): List<Map<String, Any?>> {
        val l = ArrayList<Map<String, Any?>>()
        val ungelesen = ungelesenJeThread()
        val gesperrt = gesperrteNummern()
        var sel = "${Threads.MESSAGE_COUNT} > 0"
        var args: Array<String>? = null
        if (nurThread != null) {
            sel += " AND ${Threads._ID} = ?"
            args = arrayOf(nurThread.toString())
        }
        abfragen(
            Uri.parse("${Threads.CONTENT_URI}?simple=true"),
            arrayOf(Threads._ID, Threads.SNIPPET, Threads.DATE, Threads.READ, Threads.RECIPIENT_IDS, Threads.MESSAGE_COUNT),
            sel, args, "${Threads.DATE} DESC",
        ) {
            val id = it.l(Threads._ID)
            val a = adressen(it.s(Threads.RECIPIENT_IDS))
            if (a.isEmpty()) return@abfragen
            if (a.size == 1 && gesperrt.any { g -> PhoneNumberUtils.compare(g, a[0]) }) return@abfragen
            var datum = it.l(Threads.DATE)
            if (datum in 1..9_999_999_999L) datum *= 1000
            var snippet = it.s(Threads.SNIPPET) ?: ""
            if (snippet.isEmpty()) snippet = letzterText(id)
            l.add(
                mapOf(
                    "id" to id,
                    "adressen" to a,
                    "namen" to a.map { x -> name(x) },
                    "snippet" to snippet,
                    "datum" to datum,
                    "ungelesen" to (ungelesen[id] ?: 0),
                    "anzahl" to it.i(Threads.MESSAGE_COUNT),
                )
            )
        }
        return l
    }

    private fun letzterText(threadId: Long): String {
        var t = ""
        abfragen(Mms.CONTENT_URI, arrayOf(Mms._ID), "${Mms.THREAD_ID} = ?", arrayOf(threadId.toString()), "${Mms.DATE} DESC LIMIT 1") {
            t = teile(it.l(Mms._ID)).first
        }
        return t
    }

    // --- Nachrichten ---

    /** Nachrichten eines Gespraechs, neueste [grenze], aelter als [vor] (ms, 0 = alle). */
    fun nachrichten(threadId: Long, vor: Long = 0, grenze: Int = 300): List<Map<String, Any?>> {
        val l = ArrayList<Map<String, Any?>>()
        val bereich = if (vor > 0) " AND ${Sms.DATE} < $vor" else ""
        abfragen(
            Sms.CONTENT_URI,
            arrayOf(Sms._ID, Sms.BODY, Sms.TYPE, Sms.ADDRESS, Sms.DATE, Sms.DATE_SENT, Sms.READ, Sms.THREAD_ID, Sms.SUBSCRIPTION_ID, Sms.STATUS),
            "${Sms.THREAD_ID} = ?$bereich", arrayOf(threadId.toString()), "${Sms.DATE} DESC LIMIT $grenze",
        ) { l.add(sms(it)) }
        val mmsBereich = if (vor > 0) " AND ${Mms.DATE} < ${vor / 1000}" else ""
        abfragen(
            Mms.CONTENT_URI,
            arrayOf(Mms._ID, Mms.DATE, Mms.DATE_SENT, Mms.READ, Mms.MESSAGE_BOX, Mms.THREAD_ID, Mms.SUBSCRIPTION_ID, Mms.STATUS, Mms.SUBJECT),
            "${Mms.THREAD_ID} = ?$mmsBereich", arrayOf(threadId.toString()), "${Mms.DATE} DESC LIMIT $grenze",
        ) { l.add(mms(it)) }
        return l.sortedBy { it["datum"] as Long }.takeLast(grenze)
    }

    fun nachricht(id: Long, mms: Boolean): Map<String, Any?>? {
        var r: Map<String, Any?>? = null
        if (mms) {
            abfragen(Uri.withAppendedPath(Mms.CONTENT_URI, id.toString()), null) { r = mms(it) }
        } else {
            abfragen(Uri.withAppendedPath(Sms.CONTENT_URI, id.toString()), null) { r = sms(it) }
        }
        return r
    }

    private fun sms(k: Cursor): Map<String, Any?> = mapOf(
        "id" to k.l(Sms._ID),
        "mms" to false,
        "threadId" to k.l(Sms.THREAD_ID),
        "adresse" to (k.s(Sms.ADDRESS) ?: ""),
        "text" to (k.s(Sms.BODY) ?: ""),
        "datum" to k.l(Sms.DATE),
        "datumGesendet" to k.l(Sms.DATE_SENT),
        "typ" to k.i(Sms.TYPE),
        "status" to k.i(Sms.STATUS),
        "gelesen" to (k.i(Sms.READ) == 1),
        "sim" to k.i(Sms.SUBSCRIPTION_ID),
        "anhaenge" to emptyList<Any>(),
    )

    private fun mms(k: Cursor): Map<String, Any?> {
        val id = k.l(Mms._ID)
        val box = k.i(Mms.MESSAGE_BOX)
        val (text, anhaenge) = teile(id)
        val absender = if (box == Mms.MESSAGE_BOX_INBOX) mmsAbsender(id) else ""
        return mapOf(
            "id" to id,
            "mms" to true,
            "threadId" to k.l(Mms.THREAD_ID),
            "adresse" to absender,
            "text" to text,
            "betreff" to (k.s(Mms.SUBJECT) ?: ""),
            "datum" to k.l(Mms.DATE) * 1000,
            "datumGesendet" to k.l(Mms.DATE_SENT) * 1000,
            "typ" to box,
            "status" to k.i(Mms.STATUS),
            "gelesen" to (k.i(Mms.READ) == 1),
            "sim" to k.i(Mms.SUBSCRIPTION_ID),
            "anhaenge" to anhaenge,
        )
    }

    private fun mmsAbsender(id: Long): String {
        var a = ""
        abfragen(Uri.parse("content://mms/$id/addr"), arrayOf(Mms.Addr.ADDRESS), "${Mms.Addr.TYPE} = 137") { a = it.s(Mms.Addr.ADDRESS) ?: "" }
        return a
    }

    /** Text und Anhaenge einer MMS (Teile ausser SMIL). */
    fun teile(mmsId: Long): Pair<String, List<Map<String, Any?>>> {
        val text = StringBuilder()
        val anhaenge = ArrayList<Map<String, Any?>>()
        abfragen(
            Uri.parse("content://mms/part"),
            arrayOf(Mms.Part._ID, Mms.Part.CONTENT_TYPE, Mms.Part.TEXT, Mms.Part.NAME, Mms.Part.FILENAME, Mms.Part.CONTENT_LOCATION),
            "${Mms.Part.MSG_ID} = ?", arrayOf(mmsId.toString()),
        ) {
            val typ = it.s(Mms.Part.CONTENT_TYPE) ?: ""
            when {
                typ == "application/smil" -> {}
                typ == "text/plain" -> {
                    if (text.isNotEmpty()) text.append('\n')
                    text.append(it.s(Mms.Part.TEXT) ?: "")
                }
                else -> anhaenge.add(
                    mapOf(
                        "teil" to it.l(Mms.Part._ID),
                        "typ" to typ,
                        "name" to (it.s(Mms.Part.FILENAME) ?: it.s(Mms.Part.NAME) ?: it.s(Mms.Part.CONTENT_LOCATION) ?: ""),
                    )
                )
            }
        }
        return text.toString() to anhaenge
    }

    fun teilLesen(teil: Long): ByteArray? = try {
        cr.openInputStream(Uri.parse("content://mms/part/$teil"))?.use { it.readBytes() }
    } catch (_: Exception) {
        null
    }

    // --- Schreiben ---

    fun gelesen(threadId: Long, ja: Boolean) {
        val v = ContentValues().apply { put(Sms.READ, if (ja) 1 else 0); put(Sms.SEEN, if (ja) 1 else 0) }
        try {
            if (ja) {
                cr.update(Sms.CONTENT_URI, v, "${Sms.THREAD_ID} = ? AND ${Sms.READ} = 0", arrayOf(threadId.toString()))
                cr.update(Mms.CONTENT_URI, v, "${Mms.THREAD_ID} = ? AND ${Mms.READ} = 0", arrayOf(threadId.toString()))
            } else {
                // wie der Fork: das ganze Gespraech als ungelesen
                cr.update(Sms.CONTENT_URI, v, "${Sms.THREAD_ID} = ?", arrayOf(threadId.toString()))
                cr.update(Mms.CONTENT_URI, v, "${Mms.THREAD_ID} = ?", arrayOf(threadId.toString()))
            }
        } catch (_: Exception) {
        }
    }

    fun loeschen(id: Long, mms: Boolean) {
        try {
            cr.delete(Uri.withAppendedPath(if (mms) Mms.CONTENT_URI else Sms.CONTENT_URI, id.toString()), null, null)
        } catch (_: Exception) {
        }
    }

    fun gespraechLoeschen(threadId: Long) {
        try {
            cr.delete(Sms.CONTENT_URI, "${Sms.THREAD_ID} = ?", arrayOf(threadId.toString()))
            cr.delete(Mms.CONTENT_URI, "${Mms.THREAD_ID} = ?", arrayOf(threadId.toString()))
        } catch (_: Exception) {
        }
    }

    fun threadId(adressen: List<String>): Long = try {
        if (adressen.size == 1) Threads.getOrCreateThreadId(c, adressen[0]) else Threads.getOrCreateThreadId(c, adressen.toSet())
    } catch (_: Exception) {
        0L
    }

    // --- Suche ---

    fun suchen(q: String): List<Map<String, Any?>> {
        val l = ArrayList<Map<String, Any?>>()
        if (q.isBlank()) return l
        val muster = "%${q.replace("%", "\\%").replace("_", "\\_")}%"
        abfragen(Sms.CONTENT_URI, null, "${Sms.BODY} LIKE ? ESCAPE '\\'", arrayOf(muster), "${Sms.DATE} DESC LIMIT 200") { l.add(sms(it)) }
        val mmsIds = LinkedHashSet<Long>()
        abfragen(
            Uri.parse("content://mms/part"), arrayOf(Mms.Part.MSG_ID),
            "${Mms.Part.CONTENT_TYPE} = 'text/plain' AND ${Mms.Part.TEXT} LIKE ? ESCAPE '\\'", arrayOf(muster),
        ) { mmsIds.add(it.l(Mms.Part.MSG_ID)) }
        for (id in mmsIds.take(100)) nachricht(id, true)?.let { l.add(it) }
        return l.sortedByDescending { it["datum"] as Long }
    }

    // --- SIM-Karten ---

    fun sims(): List<Map<String, Any?>> {
        if (!darf(Manifest.permission.READ_PHONE_STATE)) return emptyList()
        return try {
            val sm = c.getSystemService(SubscriptionManager::class.java)
            sm.activeSubscriptionInfoList?.map {
                mapOf(
                    "id" to it.subscriptionId,
                    "platz" to it.simSlotIndex + 1,
                    "name" to (it.displayName?.toString() ?: "SIM ${it.simSlotIndex + 1}"),
                    "nummer" to "",
                )
            } ?: emptyList()
        } catch (_: Exception) {
            emptyList()
        }
    }

    // --- Gesperrte Nummern (Android, nur fuer die Standard-SMS-App) ---

    fun gesperrteNummern(): List<String> {
        val l = ArrayList<String>()
        if (!SmsModus.istStandardSmsApp(c)) return l
        abfragen(BlockedNumberContract.BlockedNumbers.CONTENT_URI, arrayOf(BlockedNumberContract.BlockedNumbers.COLUMN_ORIGINAL_NUMBER)) {
            it.s(BlockedNumberContract.BlockedNumbers.COLUMN_ORIGINAL_NUMBER)?.let { n -> l.add(n) }
        }
        return l
    }

    fun nummerSperren(nr: String, ja: Boolean): Boolean = try {
        if (ja) {
            cr.insert(
                BlockedNumberContract.BlockedNumbers.CONTENT_URI,
                ContentValues().apply { put(BlockedNumberContract.BlockedNumbers.COLUMN_ORIGINAL_NUMBER, nr) },
            )
        } else {
            BlockedNumberContract.unblock(c, nr)
        }
        true
    } catch (_: Exception) {
        false
    }

    fun gesperrt(nr: String): Boolean = try {
        BlockedNumberContract.isBlocked(c, nr)
    } catch (_: Exception) {
        false
    }

    /** Unbekannte Nummern sperren (Einstellung): nur Nummern aus den Kontakten kommen durch. */
    fun unbekannt(nr: String): Boolean = darf(Manifest.permission.READ_CONTACTS) && name(nr) == null

    // --- Export/Import (Format wie Fossify Messages: JSON-Liste mit backupType) ---

    fun exportieren(mitSms: Boolean, mitMms: Boolean): String {
        val a = JSONArray()
        if (mitSms) {
            abfragen(Sms.CONTENT_URI, null, sort = "${Sms.DATE} ASC") {
                a.put(
                    JSONObject()
                        .put("sub_id", it.l(Sms.SUBSCRIPTION_ID))
                        .put("address", it.s(Sms.ADDRESS) ?: "")
                        .put("body", it.s(Sms.BODY))
                        .put("date", it.l(Sms.DATE))
                        .put("date_sent", it.l(Sms.DATE_SENT))
                        .put("locked", it.i(Sms.LOCKED))
                        .put("protocol", it.s(Sms.PROTOCOL))
                        .put("read", it.i(Sms.READ))
                        .put("status", it.i(Sms.STATUS))
                        .put("type", it.i(Sms.TYPE))
                        .put("service_center", it.s(Sms.SERVICE_CENTER))
                        .put("backupType", "sms")
                )
            }
        }
        if (mitMms) {
            abfragen(Mms.CONTENT_URI, null, sort = "${Mms.DATE} ASC") {
                val id = it.l(Mms._ID)
                val adr = JSONArray()
                abfragen(Uri.parse("content://mms/$id/addr"), arrayOf(Mms.Addr.ADDRESS, Mms.Addr.TYPE, Mms.Addr.CHARSET)) { k ->
                    adr.put(JSONObject().put("address", k.s(Mms.Addr.ADDRESS)).put("type", k.i(Mms.Addr.TYPE)).put("charset", k.i(Mms.Addr.CHARSET)))
                }
                val teile = JSONArray()
                abfragen(Uri.parse("content://mms/part"), null, "${Mms.Part.MSG_ID} = ?", arrayOf(id.toString())) { k ->
                    val pid = k.l(Mms.Part._ID)
                    val typ = k.s(Mms.Part.CONTENT_TYPE) ?: ""
                    val o = JSONObject()
                        .put("cd", k.s(Mms.Part.CONTENT_DISPOSITION))
                        .put("chset", k.s(Mms.Part.CHARSET))
                        .put("cid", k.s(Mms.Part.CONTENT_ID))
                        .put("cl", k.s(Mms.Part.CONTENT_LOCATION))
                        .put("ct", typ)
                        .put("ctt_s", k.s(Mms.Part.CT_START))
                        .put("ctt_t", k.s(Mms.Part.CT_TYPE))
                        .put("fn", k.s(Mms.Part.FILENAME))
                        .put("name", k.s(Mms.Part.NAME))
                        .put("seq", k.i(Mms.Part.SEQ))
                        .put("text", k.s(Mms.Part.TEXT))
                    if (typ != "text/plain" && typ != "application/smil") {
                        teilLesen(pid)?.let { b -> o.put("data", Base64.encodeToString(b, Base64.NO_WRAP)) }
                    }
                    teile.put(o)
                }
                a.put(
                    JSONObject()
                        .put("creator", it.s(Mms.CREATOR))
                        .put("ct_t", it.s(Mms.CONTENT_TYPE))
                        .put("d_rpt", it.i(Mms.DELIVERY_REPORT))
                        .put("date", it.l(Mms.DATE))
                        .put("date_sent", it.l(Mms.DATE_SENT))
                        .put("locked", it.i(Mms.LOCKED))
                        .put("m_type", it.i(Mms.MESSAGE_TYPE))
                        .put("msg_box", it.i(Mms.MESSAGE_BOX))
                        .put("read", it.i(Mms.READ))
                        .put("rr", it.i(Mms.READ_REPORT))
                        .put("seen", it.i(Mms.SEEN))
                        .put("text_only", it.i(Mms.TEXT_ONLY))
                        .put("st", it.s(Mms.STATUS))
                        .put("sub", it.s(Mms.SUBJECT))
                        .put("sub_cs", it.s(Mms.SUBJECT_CHARSET))
                        .put("sub_id", it.l(Mms.SUBSCRIPTION_ID))
                        .put("tr_id", it.s(Mms.TRANSACTION_ID))
                        .put("addresses", adr)
                        .put("parts", teile)
                        .put("backupType", "mms")
                )
            }
        }
        return a.toString()
    }

    /**
     * Gibt die Zahl der eingelesenen Nachrichten zurueck; doppelte (gleiche Zeit, Adresse, Text) bleiben weg.
     * [inhalt]: JSON wie Fossify Messages oder XML wie "SMS Backup & Restore" ([XmlSicherung]).
     */
    fun importieren(inhalt: String, mitSms: Boolean, mitMms: Boolean): Int {
        if (XmlSicherung.istXml(inhalt)) {
            var n = 0
            XmlSicherung.lesen(inhalt.reader(), mitSms, mitMms) { m ->
                try {
                    val o = JSONObject(m)
                    if (if (m["backupType"] == "sms") smsEinlesen(o) else mmsEinlesen(o)) n++
                } catch (_: Exception) {
                }
            }
            return n
        }
        val a = JSONArray(inhalt)
        var n = 0
        for (i in 0 until a.length()) {
            val o = a.optJSONObject(i) ?: continue
            try {
                when (o.optString("backupType")) {
                    "sms" -> if (mitSms && smsEinlesen(o)) n++
                    "mms" -> if (mitMms && mmsEinlesen(o)) n++
                }
            } catch (_: Exception) {
            }
        }
        return n
    }

    private fun smsEinlesen(o: JSONObject): Boolean {
        val adresse = o.optString("address")
        val datum = o.optLong("date")
        val text = if (o.isNull("body")) null else o.optString("body")
        var da = false
        abfragen(Sms.CONTENT_URI, arrayOf(Sms._ID), "${Sms.DATE} = ? AND ${Sms.ADDRESS} = ?", arrayOf(datum.toString(), adresse)) { da = true }
        if (da) return false
        val v = ContentValues().apply {
            put(Sms.SUBSCRIPTION_ID, o.optLong("sub_id"))
            put(Sms.ADDRESS, adresse)
            put(Sms.BODY, text)
            put(Sms.DATE, datum)
            put(Sms.DATE_SENT, o.optLong("date_sent"))
            put(Sms.LOCKED, o.optInt("locked"))
            if (!o.isNull("protocol")) put(Sms.PROTOCOL, o.optString("protocol"))
            put(Sms.READ, o.optInt("read"))
            put(Sms.STATUS, o.optInt("status"))
            put(Sms.TYPE, o.optInt("type"))
            if (!o.isNull("service_center")) put(Sms.SERVICE_CENTER, o.optString("service_center"))
            put(Sms.THREAD_ID, threadId(listOf(adresse)))
        }
        return cr.insert(Sms.CONTENT_URI, v) != null
    }

    private fun mmsEinlesen(o: JSONObject): Boolean {
        val datum = o.optLong("date")
        val trId = if (o.isNull("tr_id")) null else o.optString("tr_id")
        var da = false
        abfragen(Mms.CONTENT_URI, arrayOf(Mms._ID), "${Mms.DATE} = ?", arrayOf(datum.toString())) { da = true }
        if (da) return false
        val adr = o.optJSONArray("addresses") ?: JSONArray()
        val alle = (0 until adr.length()).mapNotNull { adr.optJSONObject(it)?.optString("address") }.filter { it.isNotBlank() && it != "insert-address-token" }.distinct()
        val v = ContentValues().apply {
            if (trId != null) put(Mms.TRANSACTION_ID, trId)
            put(Mms.SUBSCRIPTION_ID, o.optLong("sub_id"))
            if (!o.isNull("sub")) put(Mms.SUBJECT, o.optString("sub"))
            put(Mms.DATE, datum)
            put(Mms.DATE_SENT, o.optLong("date_sent"))
            put(Mms.LOCKED, o.optInt("locked"))
            put(Mms.READ, o.optInt("read"))
            put(Mms.SEEN, o.optInt("seen"))
            put(Mms.MESSAGE_TYPE, o.optInt("m_type"))
            put(Mms.MESSAGE_BOX, o.optInt("msg_box"))
            put(Mms.TEXT_ONLY, o.optInt("text_only"))
            put(Mms.DELIVERY_REPORT, o.optInt("d_rpt"))
            put(Mms.READ_REPORT, o.optInt("rr"))
            if (!o.isNull("ct_t")) put(Mms.CONTENT_TYPE, o.optString("ct_t"))
            put(Mms.THREAD_ID, threadId(alle.ifEmpty { listOf("") }))
        }
        val uri = cr.insert(Mms.CONTENT_URI, v) ?: return false
        val id = uri.lastPathSegment ?: return false
        for (i in 0 until adr.length()) {
            val x = adr.optJSONObject(i) ?: continue
            cr.insert(
                Uri.parse("content://mms/$id/addr"),
                ContentValues().apply {
                    put(Mms.Addr.ADDRESS, x.optString("address"))
                    put(Mms.Addr.TYPE, x.optInt("type"))
                    put(Mms.Addr.CHARSET, x.optInt("charset"))
                },
            )
        }
        val teile = o.optJSONArray("parts") ?: JSONArray()
        for (i in 0 until teile.length()) {
            val p = teile.optJSONObject(i) ?: continue
            val pv = ContentValues().apply {
                put(Mms.Part.MSG_ID, id)
                for ((k, spalte) in listOf(
                    "cd" to Mms.Part.CONTENT_DISPOSITION, "chset" to Mms.Part.CHARSET, "cid" to Mms.Part.CONTENT_ID,
                    "cl" to Mms.Part.CONTENT_LOCATION, "ct" to Mms.Part.CONTENT_TYPE, "ctt_s" to Mms.Part.CT_START,
                    "ctt_t" to Mms.Part.CT_TYPE, "fn" to Mms.Part.FILENAME, "name" to Mms.Part.NAME, "text" to Mms.Part.TEXT,
                )) if (!p.isNull(k)) put(spalte, p.optString(k))
                put(Mms.Part.SEQ, p.optInt("seq"))
            }
            val pu = cr.insert(Uri.parse("content://mms/$id/part"), pv) ?: continue
            if (p.has("data")) {
                try {
                    cr.openOutputStream(pu)?.use { s -> s.write(Base64.decode(p.optString("data"), Base64.DEFAULT)) }
                } catch (_: Exception) {
                }
            }
        }
        return true
    }
}
