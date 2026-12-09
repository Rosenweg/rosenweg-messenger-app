// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Nach Neustart oder Update: den Vordergrund-Dienst wieder starten, wenn er an war. */
class DienstStart : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val a = intent.action
        if (a != Intent.ACTION_BOOT_COMPLETED && a != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (!MessengerDienst.einstellungen(context).getBoolean("an", false)) return
        try {
            MessengerDienst.starten(context)
        } catch (_: Exception) {
            // Android kann den Start aus dem Hintergrund verweigern; die App startet ihn beim Oeffnen
        }
    }
}
