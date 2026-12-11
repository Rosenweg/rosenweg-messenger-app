// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import ch.rosenweg4303.basis.Zustellweg
import ch.rosenweg4303.messenger.meldung.MeldungKanal
import ch.rosenweg4303.messenger.notfall.NotfallKanal
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * "Auch ohne Internet erreichbar": Vordergrund-Dienst, der die MQTT-Verbindung
 * im WLAN Rosenweg haelt, auch wenn die App geschlossen ist. Er startet eine
 * eigene Flutter-Engine mit dem Dart-Einstieg `messengerHintergrund`
 * (lib/main.dart); dort laeuft ein eigener MessengerDienst, der Meldungen
 * selbst zeigt.
 *
 * Wann er laeuft, entscheidet der Zustellweg der Basis (rosenweg_basis `Zustellweg`,
 * Kotlin `ch.rosenweg4303.basis.Zustellweg`): Einstellung der Person, Krise oder
 * automatisch, wenn FCM nicht geht (keine Play-Dienste, kein Token, Netz ohne Internet mit
 * erreichbarem Broker). Die Basis startet und stoppt ihn auch nach einem Neustart.
 *
 * Vordergrund-Typ `specialUse` (Android 14+; Begruendung im Manifest und in
 * docs/play-richtlinien.md): `remoteMessaging` passt nicht, das ist fuer Weiterleiten
 * zwischen Geraeten.
 */
class MessengerDienst : Service() {
    companion object {
        const val KANAL = "ch.rosenweg4303.messenger/dienst"
        private const val MELDUNG_KANAL = "ch.rosenweg4303.messenger.dienst"
        private const val MELDUNG_ID = 4303

        @Volatile var laeuft = false
        @Volatile var uiSichtbar = false
        private var engine: FlutterEngine? = null
        private var notfall: MethodChannel? = null
        private var meldungKanal: MethodChannel? = null

        fun einstellungen(ctx: Context): SharedPreferences =
            ctx.getSharedPreferences("messenger_dienst", Context.MODE_PRIVATE)

        fun starten(ctx: Context) {
            ctx.startForegroundService(Intent(ctx, MessengerDienst::class.java))
        }

        fun stoppen(ctx: Context) {
            ctx.stopService(Intent(ctx, MessengerDienst::class.java))
        }

        /** Die App ist zu sehen: der Dienst zeigt dann keine eigenen Meldungen. */
        fun sichtbarSetzen(sichtbar: Boolean) {
            uiSichtbar = sichtbar
            engine?.let { MethodChannel(it.dartExecutor.binaryMessenger, KANAL).invokeMethod("sichtbar", sichtbar) }
        }
    }

    private var wlan: WifiManager.WifiLock? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(MELDUNG_KANAL, "Verbindung im WLAN", NotificationManager.IMPORTANCE_MIN).apply {
                description = "Zeigt, dass der Messenger auch ohne Internet erreichbar ist"
                setShowBadge(false)
            }
        )
        val oeffnen = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val meldung = Notification.Builder(this, MELDUNG_KANAL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle("Rosenweg Messenger")
            .setContentText("Eigene Verbindung: auch ohne Internet erreichbar (WLAN Rosenweg)")
            .setContentIntent(oeffnen)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(MELDUNG_ID, meldung, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(MELDUNG_ID, meldung)
        }
        laeuft = true
        Zustellweg.dienstGeaendert(this)
        // WLAN wach halten, damit Nachrichten auch im Ruhezustand ankommen
        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            wlan = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "rosenweg:messenger").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Exception) {
        }
        if (engine == null) {
            val lader = FlutterInjector.instance().flutterLoader()
            lader.startInitialization(applicationContext)
            lader.ensureInitializationComplete(applicationContext, null)
            val e = FlutterEngine(applicationContext)
            MethodChannel(e.dartExecutor.binaryMessenger, KANAL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "geteilt" -> result.success(einstellungen(this).getBoolean("geteilt", false))
                    "sichtbar" -> result.success(uiSichtbar)
                    else -> result.notImplemented()
                }
            }
            // Notfall-Alarm (notfall/NotfallKanal.kt); der Dienst-Isolate meldet "bereit"
            notfall = NotfallKanal.anmelden(this, e.dartExecutor.binaryMessenger)
            // Rosenweg-Meldungen mit Knoepfen (meldung/MeldungKanal.kt); der Dienst-Isolate meldet "bereit"
            meldungKanal = MeldungKanal.anmelden(this, e.dartExecutor.binaryMessenger)
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(lader.findAppBundlePath(), "messengerHintergrund")
            )
            engine = e
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

    override fun onDestroy() {
        NotfallKanal.abmelden(notfall)
        notfall = null
        MeldungKanal.abmelden(meldungKanal)
        meldungKanal = null
        engine?.destroy()
        engine = null
        try {
            wlan?.release()
        } catch (_: Exception) {
        }
        laeuft = false
        Zustellweg.dienstGeaendert(this)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
