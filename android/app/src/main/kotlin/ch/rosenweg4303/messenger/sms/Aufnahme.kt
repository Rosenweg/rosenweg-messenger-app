// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import java.io.File

/**
 * Sprachnachricht fuer eine MMS aufnehmen (der Fork rief dafuer eine fremde
 * Rekorder-App auf). Mit dem MediaRecorder von Android, ohne weiteres Paket:
 * AMR-NB in 3GPP (audio/3gpp) – klein (etwa 1,5 KB je Sekunde) und von allen
 * Telefonen abspielbar. Die Grenze der MMS ([grenze] in Bytes) stoppt die
 * Aufnahme von selbst.
 */
class Aufnahme(private val ctx: Context) {
    private var rekorder: MediaRecorder? = null
    private var datei: File? = null

    /** Grenze erreicht: die Aufnahme ist schon beendet. */
    @Volatile var voll = false
        private set

    val laeuft: Boolean get() = rekorder != null

    fun starten(grenze: Int, beiVoll: () -> Unit) {
        verwerfen()
        val f = File(ctx.cacheDir, "sprachnachricht-${System.currentTimeMillis()}.3gp")
        @Suppress("DEPRECATION")
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(ctx) else MediaRecorder()
        try {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.THREE_GPP)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AMR_NB)
            r.setOutputFile(f.absolutePath)
            // etwas Luft fuer den Kopf der MMS
            if (grenze > 0) r.setMaxFileSize((grenze * 0.95).toLong())
            r.setOnInfoListener { _, was, _ ->
                if (was == MediaRecorder.MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED) {
                    anhalten()
                    voll = true
                    beiVoll()
                }
            }
            r.prepare()
            r.start()
        } catch (e: Exception) {
            r.release()
            f.delete()
            throw e
        }
        voll = false
        rekorder = r
        datei = f
    }

    private fun anhalten() {
        val r = rekorder ?: return
        rekorder = null
        try {
            r.stop()
        } catch (_: Exception) {
            // zu kurz: keine Daten
        }
        r.release()
    }

    /** Beenden; die Aufnahme als Bytes (null = nichts aufgenommen). */
    fun beenden(): ByteArray? {
        anhalten()
        val f = datei ?: return null
        datei = null
        val b = if (f.exists() && f.length() > 0) f.readBytes() else null
        f.delete()
        return b
    }

    fun verwerfen() {
        anhalten()
        datei?.delete()
        datei = null
        voll = false
    }
}
