// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.notfall

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Nur fuer die App selbst (Manifest: exported="false"; die PendingIntents sind explizit und
 * FLAG_IMMUTABLE): Wiederhol-Wecker alle 2 min und „Verstanden“ aus der Meldung.
 */
class NotfallEmpfang : BroadcastReceiver() {
    companion object {
        const val AKTION_VERSTANDEN = "ch.rosenweg4303.messenger.NOTFALL_VERSTANDEN"
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            NotfallAlarm.AKTION_WIEDERHOLEN -> {
                // Prozess am Leben halten, waehrend der Server gefragt wird (hoechstens ~6 s)
                val r = goAsync()
                NotfallAlarm.wiederhole(context) { r.finish() }
            }
            AKTION_VERSTANDEN -> NotfallAlarm.verstanden(context)
        }
    }
}

/**
 * Neustart/Update: offenen Alarm wieder einplanen, liegengebliebene Bestaetigungen senden.
 * Nimmt nur diese zwei System-Broadcasts an, alles andere wird ignoriert.
 */
class NotfallStart : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val a = intent.action
        if (a != Intent.ACTION_BOOT_COMPLETED && a != Intent.ACTION_MY_PACKAGE_REPLACED) return
        NotfallAlarm.neuPlanen(context)
        if (NotfallAlarm.ausstehend(context).isNotEmpty()) NotfallKanal.quittungenSenden(context)
    }
}
