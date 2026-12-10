// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Eigene Toene der offenen App (lib/plattform/toene.dart): spielt eine kurze WAV-Datei
 * (aus den Assets, von Dart in den Cache geschrieben) als Hinweiston – nach Lautstaerke und
 * Stumm-Schalter des Telefons wie ein Meldungston. Der Notfall hat seine eigene Sirene
 * (notfall/NotfallSirene.kt).
 */
object Toene {
    const val NAME = "ch.rosenweg4303.messenger/toene"

    fun anmelden(c: Context, messenger: BinaryMessenger): MethodChannel {
        val app = c.applicationContext
        val k = MethodChannel(messenger, NAME)
        k.setMethodCallHandler { call, r ->
            if (call.method != "spielen") return@setMethodCallHandler r.notImplemented()
            r.success(spielen(app, call.argument<String>("pfad") ?: ""))
        }
        return k
    }

    private fun spielen(c: Context, pfad: String): Boolean {
        if (pfad.isEmpty()) return false
        return try {
            val p = MediaPlayer()
            p.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            p.setDataSource(pfad)
            p.setOnCompletionListener { it.release() }
            p.setOnErrorListener { m, _, _ ->
                m.release()
                true
            }
            p.setOnPreparedListener { it.start() }
            p.prepareAsync()
            true
        } catch (_: Exception) {
            false
        }
    }
}
