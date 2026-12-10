// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.provider.Telephony.Sms
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.graphics.drawable.IconCompat
import ch.rosenweg4303.messenger.MainActivity
import ch.rosenweg4303.messenger.MessengerDienst
import ch.rosenweg4303.messenger.R

/**
 * Meldungen zu SMS/MMS wie NotificationHelper.kt des Forks: je Gespraech eine
 * Meldung im Nachrichtenstil, Direktantwort, "Gelesen", "Löschen";
 * Sichtbarkeit auf dem Sperrbildschirm nach Einstellung; eigener Kanal je
 * Gespraech ("Eigene Benachrichtigung").
 */
object SmsMeldungen {
    const val KANAL = "ch.rosenweg4303.messenger.sms"
    private const val KANAL_FEHLER = "ch.rosenweg4303.messenger.sms.fehler"
    const val ANTWORT = "antwort"
    const val AKTION_ANTWORTEN = "ch.rosenweg4303.messenger.SMS_ANTWORTEN"
    const val AKTION_GELESEN = "ch.rosenweg4303.messenger.SMS_GELESEN"
    const val AKTION_LOESCHEN = "ch.rosenweg4303.messenger.SMS_LOESCHEN"

    fun id(threadId: Long): Int = (440_000 + (threadId % 1_000_000)).toInt()

    fun kanalFuer(c: Context, threadId: Long): String {
        val eigene = SmsZusatz.liste(c, SmsZusatz.EIGENE_MELDUNG)
        for (i in 0 until eigene.length()) if (eigene.optLong(i) == threadId) return "$KANAL.$threadId"
        return KANAL
    }

    private fun kanaeleAnlegen(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(KANAL) == null) {
            nm.createNotificationChannel(NotificationChannel(KANAL, "SMS und MMS", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Neue SMS und MMS"
            })
        }
        if (nm.getNotificationChannel(KANAL_FEHLER) == null) {
            nm.createNotificationChannel(NotificationChannel(KANAL_FEHLER, "SMS nicht gesendet", NotificationManager.IMPORTANCE_HIGH))
        }
    }

    /** Eigener Kanal fuer ein Gespraech (Ton, Vibration in den Systemeinstellungen). */
    fun eigenerKanal(c: Context, threadId: Long, titel: String): Intent {
        kanaeleAnlegen(c)
        val nm = c.getSystemService(NotificationManager::class.java)
        val id = "$KANAL.$threadId"
        if (nm.getNotificationChannel(id) == null) {
            nm.createNotificationChannel(NotificationChannel(id, titel, NotificationManager.IMPORTANCE_HIGH))
        }
        return Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, c.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, id)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    fun eigenerKanalWeg(c: Context, threadId: Long) {
        c.getSystemService(NotificationManager::class.java).deleteNotificationChannel("$KANAL.$threadId")
    }

    fun oeffnenIntent(c: Context, threadId: Long): PendingIntent {
        val i = Intent(c, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .putExtra("ziel", "sms:$threadId")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(c, id(threadId), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun aktion(c: Context, aktion: String, threadId: Long, adresse: String, nachricht: Long, mms: Boolean, veraenderlich: Boolean): PendingIntent {
        val i = Intent(c, MeldungAktion::class.java).setAction(aktion)
            .putExtra("thread", threadId).putExtra("adresse", adresse).putExtra("nachricht", nachricht).putExtra("mms", mms)
        val f = PendingIntent.FLAG_UPDATE_CURRENT or (if (veraenderlich) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE)
        val nr = when (aktion) {
            AKTION_ANTWORTEN -> 1
            AKTION_GELESEN -> 2
            else -> 3
        }
        return PendingIntent.getBroadcast(c, id(threadId) * 4 + nr, i, f)
    }

    fun neueNachricht(c: Context, threadId: Long, adresse: String, absender: String, text: String, nachricht: Long, mms: Boolean) {
        // im offenen Gespraech keine Meldung
        if (MessengerDienst.uiSichtbar && SmsKanal.aktiverThread == threadId) return
        val foto = try {
            SmsLeser(c).fotoBild(adresse)
        } catch (_: Exception) {
            null
        }
        val wer = Person.Builder().setName(absender).setKey(adresse).apply { foto?.let { setIcon(IconCompat.createWithBitmap(it)) } }.build()
        val stil = bisher(c, threadId) ?: NotificationCompat.MessagingStyle(ich())
        stil.addMessage(text.ifEmpty { "MMS" }, System.currentTimeMillis(), wer)
        zeigen(c, threadId, adresse, absender, text, nachricht, mms, stil, foto, still = false)
    }

    /**
     * Nach der Direktantwort bleibt die Meldung mit der Antwort stehen (wie
     * DirectReplyReceiver des Forks: alertOnlyOnce), statt zu verschwinden.
     * false = keine Meldung mehr da.
     */
    fun antwortZeigen(c: Context, threadId: Long, text: String): Boolean {
        val alt = aktive(c, threadId) ?: return false
        val stil = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(alt) ?: return false
        stil.addMessage(text, System.currentTimeMillis(), null as Person?)
        val x = alt.extras
        val absender = x.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val adresse = x.getString(EXTRA_ADRESSE) ?: ""
        val foto = try {
            SmsLeser(c).fotoBild(adresse)
        } catch (_: Exception) {
            null
        }
        zeigen(c, threadId, adresse, absender, text, x.getLong(EXTRA_NACHRICHT), x.getBoolean(EXTRA_MMS), stil, foto, still = true)
        return true
    }

    private const val EXTRA_ADRESSE = "rosenweg.adresse"
    private const val EXTRA_NACHRICHT = "rosenweg.nachricht"
    private const val EXTRA_MMS = "rosenweg.mms"

    private fun ich() = Person.Builder().setName("Du").build()

    private fun aktive(c: Context, threadId: Long): Notification? = try {
        c.getSystemService(NotificationManager::class.java).activeNotifications.firstOrNull { it.id == id(threadId) }?.notification
    } catch (_: Exception) {
        null
    }

    private fun bisher(c: Context, threadId: Long): NotificationCompat.MessagingStyle? =
        aktive(c, threadId)?.let { NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(it) }

    private fun zeigen(
        c: Context, threadId: Long, adresse: String, absender: String, text: String, nachricht: Long, mms: Boolean,
        stil: NotificationCompat.MessagingStyle, foto: Bitmap?, still: Boolean,
    ) {
        kanaeleAnlegen(c)
        val nm = NotificationManagerCompat.from(c)
        val eingabe = RemoteInput.Builder(ANTWORT).setLabel("Antworten").build()
        val antworten = NotificationCompat.Action.Builder(0, "Antworten", aktion(c, AKTION_ANTWORTEN, threadId, adresse, nachricht, mms, true))
            .addRemoteInput(eingabe)
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
            .setShowsUserInterface(false)
            .build()
        val kanal = kanalFuer(c, threadId)
        val b = NotificationCompat.Builder(c, kanal)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(absender)
            .setContentText(text)
            .setStyle(stil)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(oeffnenIntent(c, threadId))
            .setAutoCancel(true)
            .setOnlyAlertOnce(still)
            .setShortcutId(SmsVerknuepfungen.id(threadId))
            .addExtras(Bundle().apply {
                putString(EXTRA_ADRESSE, adresse)
                putLong(EXTRA_NACHRICHT, nachricht)
                putBoolean(EXTRA_MMS, mms)
            })
            .addAction(antworten)
            .addAction(0, "Gelesen", aktion(c, AKTION_GELESEN, threadId, adresse, nachricht, mms, false))
            .addAction(0, "Löschen", aktion(c, AKTION_LOESCHEN, threadId, adresse, nachricht, mms, false))
        // Kontaktfoto wie getNotificationBitmap des Forks
        if (foto != null) b.setLargeIcon(foto)
        when (SmsZusatz.sperrbildschirm(c)) {
            2 -> b.setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(
                NotificationCompat.Builder(c, kanal)
                    .setSmallIcon(R.mipmap.ic_launcher_monochrome)
                    .setContentTitle(absender)
                    .setContentText("Neue Nachricht")
                    .build()
            )
            3 -> b.setVisibility(NotificationCompat.VISIBILITY_SECRET)
            else -> b.setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        }
        try {
            nm.notify(id(threadId), b.build())
        } catch (_: SecurityException) {
            // keine Erlaubnis fuer Meldungen
        }
    }

    fun weg(c: Context, threadId: Long) = NotificationManagerCompat.from(c).cancel(id(threadId))

    fun sendenFehlgeschlagen(c: Context, uri: Uri, grund: String? = null) {
        if (MessengerDienst.uiSichtbar) return
        kanaeleAnlegen(c)
        var adresse = ""
        var tid = 0L
        try {
            c.contentResolver.query(uri, arrayOf(Sms.ADDRESS, Sms.THREAD_ID), null, null, null)?.use {
                if (it.moveToFirst()) {
                    adresse = it.getString(0) ?: ""
                    tid = it.getLong(1)
                }
            }
        } catch (_: Exception) {
        }
        val name = SmsLeser(c).name(adresse) ?: adresse
        val n = NotificationCompat.Builder(c, KANAL_FEHLER)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle("SMS nicht gesendet")
            .setContentText("An $name. Antippen, um es nochmals zu versuchen.")
            .setStyle(NotificationCompat.BigTextStyle().bigText(listOfNotNull(grund, "An $name. Antippen, um es nochmals zu versuchen.").joinToString("\n")))
            .setContentIntent(oeffnenIntent(c, tid))
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(c).notify(id(tid) + 500_000, n)
        } catch (_: SecurityException) {
        }
    }
}
