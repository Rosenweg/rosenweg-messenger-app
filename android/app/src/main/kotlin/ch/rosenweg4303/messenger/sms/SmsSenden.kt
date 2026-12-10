// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Telephony.Mms
import android.provider.Telephony.Sms
import android.telephony.PhoneNumberUtils
import android.telephony.SmsManager
import android.telephony.SmsMessage
import android.telephony.SubscriptionManager
import com.klinker.android.send_message.Message
import com.klinker.android.send_message.Settings
import com.klinker.android.send_message.Transaction
import java.text.Normalizer
import java.util.concurrent.Executors

/** Ein Anhang zum Senden (Bytes kommen aus Dart oder aus einer Datei der geplanten Nachricht). */
class Anhang(val bytes: ByteArray, val typ: String, val name: String)

/**
 * Senden wie Messaging.kt/MessagingUtils.kt/SmsSender.kt des Forks: SMS
 * mehrteilig ueber SmsManager mit Status gesendet/zugestellt, MMS ueber
 * org.fossify:mmslib (Transaction). MMS, wenn Anhaenge da sind, der Text
 * laenger als eine SMS ist ("lange Nachricht als MMS") oder mehrere
 * Empfaenger als Gruppe ("Gruppen-MMS").
 */
object SmsSenden {
    const val GESENDET = "ch.rosenweg4303.messenger.SMS_GESENDET"
    const val ZUGESTELLT = "ch.rosenweg4303.messenger.SMS_ZUGESTELLT"
    const val TRENNER = "|"
    private val arbeit = Executors.newSingleThreadExecutor()

    fun einfach(text: String): String =
        Normalizer.normalize(text, Normalizer.Form.NFD).replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")

    private fun einstellungen(c: Context, subId: Int?): Settings = Settings().apply {
        useSystemSending = true
        deliveryReports = SmsZusatz.zustellberichte(c)
        sendLongAsMms = SmsZusatz.langAlsMms(c)
        sendLongAsMmsAfter = 1
        group = SmsZusatz.gruppenMms(c)
        if (subId != null && subId >= 0) subscriptionId = subId
    }

    fun istLangeMms(c: Context, text: String): Boolean =
        SmsZusatz.langAlsMms(c) && SmsMessage.calculateLength(text, false)[0] > 1

    /** Laeuft im Hintergrund; Fehler kommen als Ereignis "fehler" an die App. */
    fun senden(c: Context, adressenRoh: List<String>, textRoh: String, subId: Int?, anhaenge: List<Anhang>, alteId: Long? = null, alteMms: Boolean = false) {
        val app = c.applicationContext
        arbeit.execute {
            try {
                sendenJetzt(app, adressenRoh, textRoh, subId, anhaenge)
                if (alteId != null) SmsLeser(app).loeschen(alteId, alteMms)
            } catch (e: Exception) {
                SmsKanal.melden(mapOf("art" to "fehler", "text" to (e.message ?: e.javaClass.simpleName)))
            }
            SmsKanal.melden(mapOf("art" to "geaendert"))
        }
    }

    fun sendenJetzt(c: Context, adressenRoh: List<String>, textRoh: String, subId: Int?, anhaenge: List<Anhang>) {
        val adressen = adressenRoh.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        require(adressen.isNotEmpty()) { "Keine Empfängernummer" }
        val text = if (SmsZusatz.einfacheZeichen(c)) einfach(textRoh) else textRoh
        val s = einstellungen(c, subId)
        val mms = anhaenge.isNotEmpty() || istLangeMms(c, text) || (adressen.size > 1 && s.group)
        if (mms) {
            // jeder Anhang als eigene MMS (Grenze des Anbieters), der Text mit dem letzten
            if (anhaenge.isEmpty()) {
                mmsSenden(c, text, adressen, null, s)
            } else {
                anhaenge.forEachIndexed { i, a -> mmsSenden(c, if (i == anhaenge.lastIndex) text else "", adressen, a, s) }
            }
        } else {
            smsSenden(c, text, adressen, s.subscriptionId, s.deliveryReports)
        }
        val tid = SmsLeser(c).threadId(adressen)
        SmsVerknuepfungen.benutzt(c, tid)
    }

    private fun einfuegen(c: Context, subId: Int, ziel: String, text: String, threadId: Long, typ: Int, status: Int = Sms.STATUS_NONE): Uri {
        val v = ContentValues().apply {
            put(Sms.ADDRESS, ziel)
            put(Sms.DATE, System.currentTimeMillis())
            put(Sms.READ, 1)
            put(Sms.SEEN, 1)
            put(Sms.BODY, text)
            if (subId != Settings.DEFAULT_SUBSCRIPTION_ID) put(Sms.SUBSCRIPTION_ID, subId)
            if (status != Sms.STATUS_NONE) put(Sms.STATUS, status)
            put(Sms.TYPE, typ)
            if (threadId > 0) put(Sms.THREAD_ID, threadId)
        }
        return c.contentResolver.insert(Sms.CONTENT_URI, v) ?: throw IllegalStateException("SMS nicht gespeichert")
    }

    private fun smsSenden(c: Context, text: String, adressen: List<String>, subId: Int, berichte: Boolean) {
        require(text.isNotEmpty()) { "Leere Nachricht" }
        val leser = SmsLeser(c)
        if (adressen.size > 1) {
            // Gruppe ohne MMS: Platzhalter im Gruppen-Gespraech, dann einzeln (wie der Fork)
            einfuegen(c, subId, adressen.joinToString(TRENNER), text, leser.threadId(adressen), Sms.MESSAGE_TYPE_SENT, Sms.STATUS_COMPLETE)
        }
        for (a in adressen) {
            val uri = einfuegen(c, subId, a, text, leser.threadId(listOf(a)), Sms.MESSAGE_TYPE_OUTBOX)
            try {
                val sm = smsManager(c, subId)
                val teile = sm.divideMessage(text)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                val gesendet = ArrayList<PendingIntent>()
                val zugestellt = ArrayList<PendingIntent?>()
                for (i in teile.indices) {
                    val nr = if (teile.size <= 1) 0 else i + 1
                    gesendet.add(PendingIntent.getBroadcast(c, nr, Intent(GESENDET, uri, c, SmsGesendet::class.java).putExtra("sub", subId), flags))
                    zugestellt.add(
                        if (berichte && i == teile.lastIndex) {
                            PendingIntent.getBroadcast(c, nr, Intent(ZUGESTELLT, uri, c, SmsZugestellt::class.java).putExtra("sub", subId), flags)
                        } else {
                            null
                        }
                    )
                }
                sm.sendMultipartTextMessage(PhoneNumberUtils.stripSeparators(a), null, teile, gesendet, zugestellt)
            } catch (e: Exception) {
                typSetzen(c, uri, Sms.MESSAGE_TYPE_FAILED)
                throw e
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun smsManager(c: Context, subId: Int): SmsManager {
        val id = if (subId >= 0) subId else SubscriptionManager.getDefaultSmsSubscriptionId()
        return if (android.os.Build.VERSION.SDK_INT >= 31) {
            val sm = c.getSystemService(SmsManager::class.java)
            if (id >= 0) sm.createForSubscriptionId(id) else sm
        } else if (id >= 0) {
            SmsManager.getSmsManagerForSubscriptionId(id)
        } else {
            SmsManager.getDefault()
        }
    }

    private fun mmsSenden(c: Context, text: String, adressen: List<String>, a: Anhang?, s: Settings) {
        val t = Transaction(c, s)
        val m = Message(text, adressen.toTypedArray())
        if (a != null) {
            val typ = if (a.typ == "text/plain") "application/txt" else a.typ
            m.addMedia(a.bytes, typ, a.name, a.name)
        }
        t.setExplicitBroadcastForSentMms(Intent(c, MmsGesendet::class.java))
        t.sendNewMessage(m)
    }

    fun typSetzen(c: Context, uri: Uri?, typ: Int) {
        if (uri == null) return
        try {
            c.contentResolver.update(uri, ContentValues().apply { put(Sms.TYPE, typ) }, null, null)
        } catch (_: Exception) {
        }
    }
}

/** SMS ist raus (oder nicht): Typ gesendet/fehlgeschlagen; Fehler als Meldung, wenn die App nicht offen ist. */
class SmsGesendet : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val ok = resultCode == Activity.RESULT_OK
        val uri = intent.data
        val app = context.applicationContext
        val p = goAsync()
        Thread {
            try {
                SmsSenden.typSetzen(app, uri, if (ok) Sms.MESSAGE_TYPE_SENT else Sms.MESSAGE_TYPE_FAILED)
                // ausfuehrlicher Grund (SendingErrors.kt des Forks) fuer Blase, Eigenschaften und Meldung
                val text = SendeFehler.sms(resultCode, intent.getIntExtra("errorCode", SendeFehler.KEIN_CODE))
                val schluessel = uri?.lastPathSegment?.let { "s$it" }
                if (schluessel != null) SmsZusatz.sendefehlerSetzen(app, schluessel, text)
                if (!ok && uri != null) {
                    SmsMeldungen.sendenFehlgeschlagen(app, uri, text)
                    SmsKanal.melden(mapOf("art" to "fehler", "text" to text, "schluessel" to schluessel))
                }
                SmsKanal.melden(mapOf("art" to "geaendert"))
            } finally {
                p.finish()
            }
        }.start()
    }
}

/** Zustellbericht: Status (auch CDMA wie im Fork) und Zeitpunkt. */
class SmsZugestellt : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        val pdu = intent.getByteArrayExtra("pdu") ?: return
        val format = intent.getStringExtra("format")
        var status = try {
            SmsMessage.createFromPdu(pdu, format)?.status ?: return
        } catch (_: Exception) {
            return
        }
        if (format == "3gpp2") {
            val klasse = status shr 24 and 0x03
            val code = status shr 16 and 0x3f
            status = when (klasse) {
                0 -> if (code == 0x02) Sms.STATUS_COMPLETE else Sms.STATUS_PENDING
                3 -> Sms.STATUS_FAILED
                else -> Sms.STATUS_PENDING
            }
        }
        try {
            context.contentResolver.update(uri, ContentValues().apply {
                put(Sms.STATUS, status)
                put(Sms.DATE_SENT, System.currentTimeMillis())
            }, null, null)
        } catch (_: Exception) {
        }
        SmsKanal.melden(mapOf("art" to "geaendert"))
    }
}

/** MMS ist raus (mmslib schickt das ausdruecklich hierher). */
class MmsGesendet : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val ok = resultCode == Activity.RESULT_OK
        val text = SendeFehler.mms(resultCode, intent.getIntExtra(SmsManager.EXTRA_MMS_HTTP_STATUS, 0))
        var schluessel: String? = null
        intent.getStringExtra("content_uri")?.let { u ->
            schluessel = Uri.parse(u).lastPathSegment?.let { "m$it" }
            try {
                context.contentResolver.update(Uri.parse(u), ContentValues().apply {
                    put(Mms.MESSAGE_BOX, if (ok) Mms.MESSAGE_BOX_SENT else Mms.MESSAGE_BOX_FAILED)
                }, null, null)
            } catch (_: Exception) {
            }
        }
        intent.getStringExtra("file_path")?.let { java.io.File(it).delete() }
        schluessel?.let { SmsZusatz.sendefehlerSetzen(context.applicationContext, it, text) }
        if (!ok) SmsKanal.melden(mapOf("art" to "fehler", "text" to (text ?: "MMS nicht gesendet"), "schluessel" to schluessel))
        SmsKanal.melden(mapOf("art" to "geaendert"))
    }
}
