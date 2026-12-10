// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.Service
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.IBinder
import android.provider.Telephony
import androidx.core.app.RemoteInput
import com.klinker.android.send_message.MmsReceivedReceiver

/** Gesperrt: Nummer (Android-Sperrliste), unbekannte Nummer (Einstellung) oder Stichwort. */
internal fun abweisen(c: Context, adresse: String, text: String): Boolean {
    val l = SmsLeser(c)
    if (l.gesperrt(adresse)) return true
    if (SmsZusatz.unbekannteSperren(c) && l.unbekannt(adresse)) return true
    return SmsZusatz.stichwortGesperrt(c, text)
}

/** SMS_DELIVER: nur die Standard-SMS-App bekommt das und muss selbst speichern (wie SmsReceiver.kt). */
class SmsEmpfang : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val p = goAsync()
        val c = context.applicationContext
        Thread {
            try {
                val teile = Telephony.Sms.Intents.getMessagesFromIntent(intent)
                if (teile.isNullOrEmpty()) return@Thread
                val adresse = teile.last().originatingAddress.orEmpty()
                if (adresse.isBlank()) return@Thread
                val text = buildString { teile.forEach { append(it.messageBody.orEmpty()) } }
                if (abweisen(c, adresse, text)) return@Thread
                val leser = SmsLeser(c)
                val tid = leser.threadId(listOf(adresse))
                val v = ContentValues().apply {
                    put(Telephony.Sms.ADDRESS, adresse)
                    put(Telephony.Sms.SUBJECT, teile.last().pseudoSubject.orEmpty())
                    put(Telephony.Sms.BODY, text)
                    put(Telephony.Sms.DATE, System.currentTimeMillis())
                    put(Telephony.Sms.DATE_SENT, teile.last().timestampMillis)
                    put(Telephony.Sms.READ, 0)
                    put(Telephony.Sms.SEEN, 0)
                    put(Telephony.Sms.THREAD_ID, tid)
                    put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_INBOX)
                    put(Telephony.Sms.SUBSCRIPTION_ID, intent.getIntExtra("subscription", -1))
                }
                val uri = try {
                    c.contentResolver.insert(Telephony.Sms.CONTENT_URI, v)
                } catch (_: Exception) {
                    null
                }
                SmsZusatz.ausArchivBeiNeuem(c, tid)
                SmsVerknuepfungen.benutzt(c, tid)
                val name = SmsZusatz.eigenerName(c, tid) ?: leser.name(adresse) ?: adresse
                SmsMeldungen.neueNachricht(c, tid, adresse, name, text, uri?.lastPathSegment?.toLongOrNull() ?: 0L, false)
                SmsKanal.melden(mapOf("art" to "neu", "thread" to tid))
            } finally {
                p.finish()
            }
        }.start()
    }
}

/**
 * MMS: mmslib laedt die MMS herunter und ruft dann hier (Empfaenger mit
 * taskAffinity MMS_RECEIVED, wie im Fork).
 */
class MmsEmpfang : MmsReceivedReceiver() {
    override fun isAddressBlocked(context: Context, address: String): Boolean {
        val l = SmsLeser(context)
        return l.gesperrt(address) || (SmsZusatz.unbekannteSperren(context) && l.unbekannt(address))
    }

    override fun isContentBlocked(context: Context, content: String): Boolean = SmsZusatz.stichwortGesperrt(context, content)

    override fun onMessageReceived(context: Context, messageUri: Uri?) {
        val c = context.applicationContext
        Thread {
            val leser = SmsLeser(c)
            val id = messageUri?.lastPathSegment?.toLongOrNull()
            val n = if (id != null) leser.nachricht(id, true) else null
            if (n == null) {
                SmsKanal.melden(mapOf("art" to "geaendert"))
                return@Thread
            }
            val tid = n["threadId"] as Long
            val adresse = n["adresse"] as String
            SmsZusatz.ausArchivBeiNeuem(c, tid)
            SmsVerknuepfungen.benutzt(c, tid)
            val name = SmsZusatz.eigenerName(c, tid) ?: leser.name(adresse) ?: adresse
            val text = (n["text"] as String).ifEmpty { "📎 Anhang" }
            SmsMeldungen.neueNachricht(c, tid, adresse, name, text, n["id"] as Long, true)
            SmsKanal.melden(mapOf("art" to "neu", "thread" to tid))
        }.start()
    }

    override fun onError(context: Context, error: String) {
        SmsKanal.melden(mapOf("art" to "fehler", "text" to "MMS konnte nicht geladen werden"))
    }
}

/** "Mit Nachricht antworten" bei einem Anruf (RESPOND_VIA_MESSAGE), wie HeadlessSmsSendService. */
class KopflosSenden : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val daten = intent?.dataString
            val text = intent?.getStringExtra(Intent.EXTRA_TEXT)
            if (daten != null && !text.isNullOrEmpty()) {
                val nummer = Uri.decode(daten.substringAfter(':').substringBefore('?')).trim()
                SmsSenden.senden(this, nummer.split(',', ';'), text, null, emptyList())
            }
        } catch (_: Exception) {
        }
        stopSelf(startId)
        return START_NOT_STICKY
    }
}

/** Aktionen der Meldung: Antworten (Direktantwort), Gelesen, Löschen. */
class MeldungAktion : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val c = context.applicationContext
        val tid = intent.getLongExtra("thread", 0L)
        val adresse = intent.getStringExtra("adresse") ?: ""
        val p = goAsync()
        Thread {
            // nach der Direktantwort bleibt die Meldung mit der Antwort stehen (wie der Fork)
            var stehen = false
            try {
                val leser = SmsLeser(c)
                when (intent.action) {
                    SmsMeldungen.AKTION_ANTWORTEN -> {
                        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(SmsMeldungen.ANTWORT)?.toString()
                        if (!text.isNullOrBlank()) {
                            val adressen = leser.gespraeche(tid).firstOrNull()?.get("adressen") as? List<*>
                            val gesendet = if (SmsZusatz.einfacheZeichen(c)) SmsSenden.einfach(text) else text
                            SmsSenden.sendenJetzt(c, adressen?.map { it.toString() } ?: listOf(adresse), text, SmsZusatz.simFuer(c, tid), emptyList())
                            leser.gelesen(tid, true)
                            stehen = SmsMeldungen.antwortZeigen(c, tid, gesendet)
                        }
                    }
                    SmsMeldungen.AKTION_GELESEN -> leser.gelesen(tid, true)
                    SmsMeldungen.AKTION_LOESCHEN -> {
                        val id = intent.getLongExtra("nachricht", 0L)
                        if (id > 0) leser.loeschen(id, intent.getBooleanExtra("mms", false))
                    }
                }
            } catch (e: Exception) {
                SmsKanal.melden(mapOf("art" to "fehler", "text" to (e.message ?: "Fehler")))
            } finally {
                if (!stehen) SmsMeldungen.weg(c, tid)
                SmsKanal.melden(mapOf("art" to "geaendert"))
                p.finish()
            }
        }.start()
    }
}
