// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.role.RoleManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.provider.Telephony
import android.util.Log
import androidx.core.app.NotificationCompat
import ch.rosenweg4303.messenger.BuildConfig
import ch.rosenweg4303.messenger.R

/**
 * SMS/MMS nur auf geteilten Rosenweg-Telefonen (wie RosenwegSmsModus.kt im
 * Kotlin-Fork, Stefan 26.11.2026).
 *
 * - Geteiltes Telefon = Rosenweg Geraet ist installiert (ContentProvider
 *   content://ch.rosenweg4303.telefon.anlage aufloesbar). Dort ist die App
 *   Standard-SMS-App: SMS/MMS empfangen und senden, Rosenweg-Chats daneben.
 * - Privates Telefon: nur Rosenweg Messenger. Die SMS-Bausteine sind per
 *   PackageManager aus (die App steht dann nicht in der Auswahl der SMS-Apps).
 *   Ist sie (aus einer frueheren Version) noch Standard-SMS-App, kommt ein
 *   Hinweis mit dem Weg zu "Standard-Apps" - die Rolle kann eine App nicht
 *   selbst abgeben. SMS werden nie geloescht.
 * - Privat gibt die App ausserdem SMS-, Kontakte-, Telefonstatus- und
 *   Mikrofonrecht zurueck (frueher auf einem geteilten Telefon erteilt), ab
 *   Android 13 (revokeSelfPermissionsOnKill, wirkt beim naechsten Ende des
 *   Prozesses). Aeltere Android-Versionen koennen das nicht; dort bleiben die
 *   Rechte stehen, werden aber nicht benutzt (Bausteine aus).
 *
 * Abgleich: Start der App, Neustart/Update, Wechsel der Standard-SMS-App und
 * alle 30 Minuten (Rosenweg Geraet kann nachtraeglich kommen oder gehen).
 */
object SmsModus {
    private const val TAG = "SmsModus"
    private const val ANLAGE = "ch.rosenweg4303.telefon.anlage"
    private const val KANAL = "ch.rosenweg4303.messenger.einrichtung"
    private const val NOTIF_ROLLE = 4311
    const val WECKER = "ch.rosenweg4303.messenger.SMS_MODUS_PRUEFEN"
    private const val WECKER_REQ = 4312

    const val ROLLE_TITEL = "Gewohnte SMS-App wieder einstellen"
    const val ROLLE_TEXT =
        "Auf privaten Telefonen ist der Rosenweg Messenger nur für Rosenweg-Chats da, nicht für SMS.\n\n" +
            "Im Moment ist er noch deine Standard-SMS-App, nimmt aber keine SMS an. Damit du weiter SMS " +
            "bekommst, stelle jetzt um – das kann nur Android: Tippe auf „Standard-Apps öffnen“, dann auf " +
            "„SMS-App“, und wähle deine gewohnte SMS-App (z. B. Google Messages).\n\n" +
            "Deine SMS bleiben erhalten – sie liegen im SMS-Speicher von Android."

    /** SMS/MMS-Bausteine des Manifests, die auf privaten Telefonen aus sind. */
    val BAUSTEINE = listOf(
        // ohne diese vier ist die App fuer Android keine SMS-App (Rolle nicht waehlbar)
        "ch.rosenweg4303.messenger.sms.SmsEmpfang",
        "com.android.mms.transaction.PushReceiver",
        "ch.rosenweg4303.messenger.sms.KopflosSenden",
        "ch.rosenweg4303.messenger.SmsEingang",
        // Rest: Senden, Status, MMS, geplante SMS, Aktionen der Meldung
        "com.android.mms.transaction.TransactionService",
        "ch.rosenweg4303.messenger.sms.MmsEmpfang",
        "ch.rosenweg4303.messenger.sms.MmsGesendet",
        "ch.rosenweg4303.messenger.sms.SmsGesendet",
        "ch.rosenweg4303.messenger.sms.SmsZugestellt",
        "ch.rosenweg4303.messenger.sms.GeplantWecker",
        "ch.rosenweg4303.messenger.sms.GeplantNeuStellen",
        "ch.rosenweg4303.messenger.sms.MeldungAktion",
    )

    fun geraetDa(c: Context): Boolean = try {
        c.packageManager.resolveContentProvider(ANLAGE, 0) != null
    } catch (_: Exception) {
        false
    }

    fun istStandardSmsApp(c: Context): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val rm = c.getSystemService(RoleManager::class.java)
            rm != null && rm.isRoleAvailable(RoleManager.ROLE_SMS) && rm.isRoleHeld(RoleManager.ROLE_SMS)
        } else {
            Telephony.Sms.getDefaultSmsPackage(c) == c.packageName
        }
    } catch (_: Exception) {
        false
    }

    /** Hat das Geraet ueberhaupt Telefonie (Tablets ohne SIM: nein)? */
    fun telefonie(c: Context): Boolean = c.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)

    /** Play-Fassung: nie SMS (Bausteine fehlen im Manifest), auch mit Rosenweg Geraet. */
    fun geteilt(c: Context) = !BuildConfig.ROSENWEG_PLAY && geraetDa(c)

    fun abgleichen(c: Context): Boolean {
        val an = geteilt(c)
        val soll = if (an) PackageManager.COMPONENT_ENABLED_STATE_DEFAULT else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val pm = c.packageManager
        for (klasse in BAUSTEINE) {
            val cn = ComponentName(c.packageName, klasse)
            try {
                if (pm.getComponentEnabledSetting(cn) != soll) pm.setComponentEnabledSetting(cn, soll, PackageManager.DONT_KILL_APP)
            } catch (e: Exception) {
                Log.w(TAG, "Baustein $klasse: ${e.javaClass.simpleName}")
            }
        }
        rolleHinweis(c, !an && istStandardSmsApp(c))
        if (!an) rechteZurueckgeben(c)
        weckerStellen(c)
        return an
    }

    /** Nur auf geteilten Telefonen gebraucht (SMS/MMS, Namen zu Nummern, MMS-Sprachnachricht). */
    private val NUR_GETEILT = listOf(
        android.Manifest.permission.READ_SMS,
        android.Manifest.permission.SEND_SMS,
        android.Manifest.permission.RECEIVE_SMS,
        android.Manifest.permission.RECEIVE_MMS,
        android.Manifest.permission.RECEIVE_WAP_PUSH,
        android.Manifest.permission.READ_PHONE_STATE,
        android.Manifest.permission.READ_CONTACTS,
        android.Manifest.permission.RECORD_AUDIO,
    )

    private fun rechteZurueckgeben(c: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val erteilt = NUR_GETEILT.filter { c.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        if (erteilt.isEmpty()) return
        try {
            c.revokeSelfPermissionsOnKill(erteilt)
            Log.i(TAG, "Rechte zurueck: ${erteilt.size}")
        } catch (e: Exception) {
            Log.w(TAG, "Rechte zurueckgeben: ${e.javaClass.simpleName}")
        }
    }

    val standardAppsEinstellung: Intent
        get() = Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    private fun rolleHinweis(c: Context, zeigen: Boolean) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        if (!zeigen) {
            nm.cancel(NOTIF_ROLLE)
            return
        }
        try {
            if (nm.getNotificationChannel(KANAL) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(KANAL, "Einrichtung", NotificationManager.IMPORTANCE_HIGH).apply {
                        description = "Hinweise, wenn auf dem Handy etwas umzustellen ist"
                    }
                )
            }
            val pi = PendingIntent.getActivity(
                c, NOTIF_ROLLE, standardAppsEinstellung,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            val n = NotificationCompat.Builder(c, KANAL)
                .setSmallIcon(R.mipmap.ic_launcher_monochrome)
                .setContentTitle(ROLLE_TITEL)
                .setContentText("Rosenweg Messenger ist noch Standard-SMS-App. Antippen und ändern.")
                .setStyle(NotificationCompat.BigTextStyle().bigText(ROLLE_TEXT))
                .setContentIntent(pi)
                .addAction(0, "Standard-Apps öffnen", pi)
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .build()
            nm.notify(NOTIF_ROLLE, n)
        } catch (e: SecurityException) {
            Log.w(TAG, "Hinweis Standard-SMS-App: ${e.javaClass.simpleName}")
        }
    }

    private fun weckerStellen(c: Context) {
        val i = Intent(c, SmsModusEmpfang::class.java).setAction(WECKER)
        val flags = PendingIntent.FLAG_IMMUTABLE
        if (PendingIntent.getBroadcast(c, WECKER_REQ, i, flags or PendingIntent.FLAG_NO_CREATE) != null) return
        val am = c.getSystemService(AlarmManager::class.java) ?: return
        try {
            am.setInexactRepeating(
                AlarmManager.ELAPSED_REALTIME,
                SystemClock.elapsedRealtime() + AlarmManager.INTERVAL_HALF_HOUR,
                AlarmManager.INTERVAL_HALF_HOUR,
                PendingIntent.getBroadcast(c, WECKER_REQ, i, flags or PendingIntent.FLAG_UPDATE_CURRENT),
            )
        } catch (e: Exception) {
            Log.w(TAG, "Wecker: ${e.javaClass.simpleName}")
        }
    }
}

/** Immer an: Neustart, Update, Wechsel der Standard-SMS-App, 30-Minuten-Wecker. */
class SmsModusEmpfang : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SmsModus.abgleichen(context.applicationContext)
        SmsKanal.melden(mapOf("art" to "modus"))
    }
}
