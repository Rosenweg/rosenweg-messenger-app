// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Kurzer Vordergrund-Dienst (Typ mediaPlayback) waehrend der Sirene: haelt den Prozess am
 * Leben, damit Android ihn nach einem FCM- oder Wecker-Empfang nicht einfriert, solange die
 * Sirene spielt. Seine Meldung IST die Notfall-Meldung (gleiche Nummer); nach der Sirene
 * bleibt sie stehen ([STOP_FOREGROUND_DETACH]) und der Dienst endet.
 */
class NotfallSirene : Service() {
    private val haupt = Handler(Looper.getMainLooper())
    private val ende = Runnable {
        stopForeground(STOP_FOREGROUND_DETACH)
        stopSelf()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val o = NotfallAlarm.offen(this)
        if (o == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        val m = NotfallAlarm.meldung(applicationContext, o)
        try {
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                startForeground(NotfallAlarm.MELDUNG_ID, m, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(NotfallAlarm.MELDUNG_ID, m)
            }
        } catch (_: Exception) {
            stopSelf()
            return START_NOT_STICKY
        }
        haupt.removeCallbacks(ende)
        haupt.postDelayed(ende, NotfallAlarm.SIRENE_MAX_MS + 2_000L)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        haupt.removeCallbacks(ende)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
