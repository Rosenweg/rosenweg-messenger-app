// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.LocusIdCompat
import ch.rosenweg4303.messenger.MainActivity
import ch.rosenweg4303.messenger.MessengerDienst
import ch.rosenweg4303.messenger.R
import java.text.DateFormat
import java.util.Date

/** Eine Rosenweg-Nachricht fuer die Meldung (aus Dart: SystemHinweise oder FCM). */
data class ChatNachricht(
    val meldungId: Int,
    val convId: String,
    /** Titel wie auf den anderen Plattformen ("Hans · Bewohner"). */
    val titel: String,
    /** Wer schrieb; leer = unbekannt (neutrale Meldung). */
    val absender: String,
    /** Name der Gruppe; leer = Direktnachricht. */
    val chat: String,
    val text: String,
    /** clientMsgId (doppelt aus FCM und MQTT = einmal). */
    val nachricht: String,
    val zeit: Long,
    /** Direktantwort (nicht in Kanaelen, in denen nur bestimmte Personen schreiben). */
    val antworten: Boolean,
    /** Person (userId), fuer die die Meldung gilt; leer = keine Knoepfe. */
    val konto: String = "",
)

/**
 * Meldungen zu Rosenweg-Chats wie NotificationHelper.kt der Kotlin-App und
 * sms/SmsMeldungen.kt: je Chat eine Meldung im Nachrichtenstil, "Antworten" (Direktantwort,
 * sendet ueber den Messenger auch bei geschlossener App) und "Als gelesen markieren",
 * Verknuepfung je Chat. Dazu die Verlaufsanfrage eines neuen eigenen Geraets mit
 * "Bestätigen"/"Ablehnen" (wie MessengerVerbindung.kt der Kotlin-App).
 *
 * Kanal wie bisher (rosenweg_basis `Benachrichtigung`, kanal `nachrichten`): die
 * Einstellungen der Person zum Kanal bleiben.
 */
object ChatMeldungen {
    const val KANAL = "ch.rosenweg4303.messenger.nachrichten"
    const val ANTWORT = "antwort"
    const val AKTION_ANTWORTEN = "ch.rosenweg4303.messenger.CHAT_ANTWORTEN"
    const val AKTION_GELESEN = "ch.rosenweg4303.messenger.CHAT_GELESEN"
    const val AKTION_BESTAETIGEN = "ch.rosenweg4303.messenger.VERLAUF_BESTAETIGEN"
    const val AKTION_ABLEHNEN = "ch.rosenweg4303.messenger.VERLAUF_ABLEHNEN"
    private const val GEZEIGT = "rosenweg.nachrichten"
    private const val HOECHSTENS = 8

    fun verlaufId(anfrage: String) = 460_000 + (anfrage.hashCode() and 0xffff)
    fun fehlerId(convId: String) = 530_000 + (convId.hashCode() and 0xffff)

    private fun kanalAnlegen(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(KANAL) == null) {
            nm.createNotificationChannel(NotificationChannel(KANAL, "Nachrichten", NotificationManager.IMPORTANCE_HIGH))
        }
    }

    fun oeffnenIntent(c: Context, convId: String): PendingIntent {
        val i = Intent(c, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .setData(Uri.parse("rosenweg://chat/${Uri.encode(convId)}"))
            .putExtra("ziel", if (convId.isEmpty()) "verlauf" else "chat:$convId")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(c, convId.hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /**
     * Knopf einer Chat-Meldung. Chat, Meldung und Person stehen in der Data-URI
     * (rosenweg://chat/<convId>/<meldungId>/<konto>/<knopf>): "Antworten" ist veraenderlich (fuer
     * das RemoteInput-Ergebnis), aber eine fremde App mit Zugriff auf die Meldung kann per fillIn
     * nur Extras setzen, nicht die URI (kein FILL_IN_DATA) – [ChatAktion] liest nur die URI.
     */
    private fun aktion(c: Context, aktion: String, n: ChatNachricht, veraenderlich: Boolean): PendingIntent {
        val i = Intent(c, ChatAktion::class.java).setAction(aktion)
            .setData(chatUri(n.convId, n.meldungId, n.konto, aktion))
            .putExtra("titel", n.chat.ifEmpty { n.absender.ifEmpty { n.titel } })
        val f = PendingIntent.FLAG_UPDATE_CURRENT or (if (veraenderlich) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE)
        return PendingIntent.getBroadcast(c, n.meldungId, i, f)
    }

    fun knopf(aktion: String) = aktion.substringAfterLast('.')

    fun chatUri(convId: String, meldungId: Int, konto: String, aktion: String): Uri =
        Uri.parse("rosenweg://chat/${Uri.encode(convId)}/$meldungId/${Uri.encode(konto)}/${knopf(aktion)}")

    private fun aktive(c: Context, id: Int) = try {
        c.getSystemService(NotificationManager::class.java).activeNotifications.firstOrNull { it.id == id }?.notification
    } catch (_: Exception) {
        null
    }

    /** Neue Nachricht: an die Meldung des Chats anhaengen (gleiche Nachricht nur einmal). */
    fun nachricht(c: Context, n: ChatNachricht) {
        // App offen: sie zeigt es selbst (wie bisher)
        if (MessengerDienst.uiSichtbar) return
        kanalAnlegen(c)
        val alt = aktive(c, n.meldungId)
        val gezeigt = ArrayList(alt?.extras?.getStringArrayList(GEZEIGT) ?: arrayListOf())
        if (n.nachricht.isNotEmpty() && n.nachricht in gezeigt) return
        if (n.nachricht.isNotEmpty()) gezeigt.add(n.nachricht)
        while (gezeigt.size > 50) gezeigt.removeAt(0)

        val ich = Person.Builder().setName("Du").setKey("ich").build()
        val stil = alt?.let { NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(it) }
            ?: NotificationCompat.MessagingStyle(ich)
        val wer = Person.Builder().setName(n.absender.ifEmpty { n.titel }).setKey("${n.convId}|${n.absender}").build()
        stil.addMessage(n.text, if (n.zeit > 0) n.zeit else System.currentTimeMillis(), wer)
        while (stil.messages.size > HOECHSTENS) stil.messages.removeAt(0)
        if (n.chat.isNotEmpty()) {
            stil.setConversationTitle(n.chat)
            stil.setGroupConversation(true)
        }
        // zuerst die Verknuepfung: nur mit ihr gilt die Meldung als Unterhaltung (Android 11+)
        ChatVerknuepfungen.benutzt(c, n.convId, n.chat.ifEmpty { n.absender.ifEmpty { n.titel } }, listOfNotNull(n.absender.ifEmpty { null }))
        posten(c, n, stil, gezeigt, leise = false)
    }

    private fun posten(c: Context, n: ChatNachricht, stil: NotificationCompat.MessagingStyle, gezeigt: ArrayList<String>, leise: Boolean) {
        val b = NotificationCompat.Builder(c, KANAL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(n.titel)
            .setContentText(n.text)
            .setStyle(stil)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(oeffnenIntent(c, n.convId))
            .setAutoCancel(true)
            .setOnlyAlertOnce(leise)
            .setShortcutId(ChatVerknuepfungen.id(n.convId))
            .setLocusId(LocusIdCompat(ChatVerknuepfungen.id(n.convId)))
            .addExtras(Bundle().apply { putStringArrayList(GEZEIGT, gezeigt) })
        // ohne Person keine Knoepfe (ein Auftrag muss einer Person gehoeren)
        if (n.antworten && n.konto.isNotEmpty()) {
            val eingabe = RemoteInput.Builder(ANTWORT).setLabel("Antworten").build()
            b.addAction(
                NotificationCompat.Action.Builder(0, "Antworten", aktion(c, AKTION_ANTWORTEN, n, true))
                    .addRemoteInput(eingabe)
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                    .setShowsUserInterface(false)
                    .build()
            )
        }
        if (n.konto.isNotEmpty()) {
            b.addAction(
                NotificationCompat.Action.Builder(0, "Als gelesen markieren", aktion(c, AKTION_GELESEN, n, false))
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
                    .setShowsUserInterface(false)
                    .build()
            )
        }
        try {
            NotificationManagerCompat.from(c).notify(n.meldungId, b.build())
        } catch (_: SecurityException) {
            // keine Erlaubnis fuer Meldungen
        }
    }

    /**
     * Nach "Antworten": die eigene Antwort in die Meldung (sonst dreht Android weiter das
     * Rad), leise. Ohne offene Meldung nichts.
     */
    fun geantwortet(c: Context, meldungId: Int, convId: String, konto: String, titel: String, text: String) {
        val alt = aktive(c, meldungId) ?: return
        val stil = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(alt) ?: return
        stil.addMessage(text, System.currentTimeMillis(), null as Person?)
        while (stil.messages.size > HOECHSTENS) stil.messages.removeAt(0)
        val gezeigt = ArrayList(alt.extras?.getStringArrayList(GEZEIGT) ?: arrayListOf())
        val antworten = alt.actions?.any { it.remoteInputs?.isNotEmpty() == true } ?: true
        val n = ChatNachricht(
            meldungId = meldungId, convId = convId, titel = alt.extras?.getCharSequence(NotificationCompat.EXTRA_TITLE)?.toString() ?: titel,
            absender = "", chat = stil.conversationTitle?.toString() ?: "", text = text, nachricht = "", zeit = 0L, antworten = antworten,
            konto = konto,
        )
        posten(c, n, stil, gezeigt, leise = true)
    }

    /** Neues eigenes Geraet will den Verlauf: Text wie die App (Gerät, Zeit, Schlüssel), zwei Knoepfe. */
    fun verlaufsanfrage(c: Context, anfrage: String, name: String, zeit: Long, fingerabdruck: String, konto: String) {
        if (anfrage.isEmpty() || konto.isEmpty()) return
        kanalAnlegen(c)
        val z = if (zeit > 0) DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(zeit)) else "?"
        val text = "Nur bestätigen, wenn du dich gerade selbst auf einem neuen Gerät angemeldet hast.\n" +
            "Gerät: $name\nZeit: $z\nSchlüssel: $fingerabdruck"
        fun knopf(aktion: String): PendingIntent {
            val art = if (aktion == AKTION_BESTAETIGEN) "confirm" else "deny"
            val i = Intent(c, ChatAktion::class.java).setAction(aktion)
                .setData(Uri.parse("rosenweg://verlauf/${Uri.encode(anfrage)}/${Uri.encode(konto)}/$art"))
                .putExtra("anfrage", anfrage)
                .putExtra("fingerabdruck", fingerabdruck)
            return PendingIntent.getBroadcast(c, verlaufId(anfrage), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val b = NotificationCompat.Builder(c, KANAL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle("Neues Gerät will deinen Verlauf")
            .setContentText("Gerät: $name · Schlüssel: $fingerabdruck")
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(oeffnenIntent(c, ""))
            .setAutoCancel(true)
            // auf dem Sperrbildschirm nur der Titel; Bestaetigen nur entsperrt
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .addAction(
                NotificationCompat.Action.Builder(0, "Ablehnen", knopf(AKTION_ABLEHNEN))
                    .setShowsUserInterface(false)
                    .setAuthenticationRequired(true)
                    .build()
            )
            .addAction(
                NotificationCompat.Action.Builder(0, "Bestätigen", knopf(AKTION_BESTAETIGEN))
                    .setShowsUserInterface(false)
                    .setAuthenticationRequired(true)
                    .build()
            )
        try {
            NotificationManagerCompat.from(c).notify(verlaufId(anfrage), b.build())
        } catch (_: SecurityException) {
        }
    }

    /** Ein Knopf ging nicht (Antwort nicht gesendet, Anfrage nicht mehr offen …). */
    fun fehler(c: Context, a: Auftrag, grund: String) {
        kanalAnlegen(c)
        val (titel, text, id) = when (a.art) {
            Auftrag.ANTWORTEN -> Triple(
                "Antwort nicht gesendet",
                "${a.titel.ifEmpty { "Chat" }}: „${a.text.take(80)}“ – $grund Antippen, um den Chat zu öffnen.",
                fehlerId(a.convId),
            )
            Auftrag.VERLAUF -> Triple("Verlaufsanfrage", grund, verlaufId(a.anfrage))
            else -> return
        }
        val n = NotificationCompat.Builder(c, KANAL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(titel)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(oeffnenIntent(c, a.convId))
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(c).notify(id, n)
        } catch (_: SecurityException) {
        }
    }

    fun weg(c: Context, id: Int) = NotificationManagerCompat.from(c).cancel(id)

    /** Abmelden: alle Meldungen des Kanals (Chats, Verlaufsanfragen, Fehler) weg – samt Knoepfen. */
    fun alleWeg(c: Context) {
        try {
            val nm = c.getSystemService(NotificationManager::class.java)
            for (s in nm.activeNotifications) {
                if (s.notification.channelId == KANAL) nm.cancel(s.tag, s.id)
            }
        } catch (_: Exception) {
        }
    }
}
