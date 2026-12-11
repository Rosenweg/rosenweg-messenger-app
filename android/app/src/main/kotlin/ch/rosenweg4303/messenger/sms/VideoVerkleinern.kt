// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.content.Context
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File

/**
 * Videos fuer das MMS-Limit verkleinern, wie die Bilder (lib/seiten/sms_gespraech.dart
 * mmsTauglich): neu kodieren als H.264/AAC in MP4 mit kleinerer Hoehe und einer
 * Bitrate, die aus Grenze und Laenge folgt. Passt es nicht, eine Stufe kleiner;
 * ist das Video zu lang fuer die Grenze, gar nicht erst.
 *
 * Mit androidx.media3 Transformer (Open Source, Apache-2.0); der Fork
 * verkleinerte Videos nicht.
 */
object VideoVerkleinern {
    private val haupt by lazy { Handler(Looper.getMainLooper()) }

    /** Hoehen in Pixeln, von gross nach klein. */
    private val STUFEN = listOf(480, 360, 240, 144)

    /** Ton (AAC) rechnen wir mit dieser Bitrate, Bild bekommt den Rest. */
    private const val TON_BITS = 64_000
    private const val BILD_MIN_BITS = 48_000

    /** Bitrate fuers Bild: 85 % der Grenze (Kopf der MP4 und MMS) auf die Laenge verteilt; null = zu lang. */
    fun bildBitrate(grenze: Int, dauerMs: Long): Int? {
        if (dauerMs <= 0) return null
        val bits = grenze.toLong() * 8 * 85 / 100 * 1000 / dauerMs - TON_BITS
        return if (bits < BILD_MIN_BITS) null else bits.coerceAtMost(2_000_000).toInt()
    }

    /** [fertig] kommt auf dem Haupt-Thread: die neuen Bytes oder null (geht nicht kleiner). */
    fun verkleinern(ctx: Context, bytes: ByteArray, grenze: Int, fertig: (ByteArray?) -> Unit) {
        val ein = File(ctx.cacheDir, "video-ein-${System.currentTimeMillis()}")
        try {
            ein.writeBytes(bytes)
        } catch (_: Exception) {
            fertig(null)
            return
        }
        val dauer = try {
            MediaMetadataRetriever().run {
                try {
                    setDataSource(ein.absolutePath)
                    extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                } finally {
                    release()
                }
            }
        } catch (_: Exception) {
            0L
        }
        val bitrate = bildBitrate(grenze, dauer)
        if (bitrate == null) {
            ein.delete()
            fertig(null)
            return
        }
        haupt.post { stufe(ctx, ein, grenze, bitrate, 0) { b -> ein.delete(); fertig(b) } }
    }

    private fun stufe(ctx: Context, ein: File, grenze: Int, bitrate: Int, i: Int, fertig: (ByteArray?) -> Unit) {
        if (i >= STUFEN.size) {
            fertig(null)
            return
        }
        val aus = File(ctx.cacheDir, "video-aus-${System.currentTimeMillis()}.mp4")
        val weiter = { b: ByteArray? ->
            aus.delete()
            if (b != null && b.size <= grenze) fertig(b) else stufe(ctx, ein, grenze, bitrate * 3 / 4, i + 1, fertig)
        }
        try {
            val kodierer = DefaultEncoderFactory.Builder(ctx)
                .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).build())
                .build()
            val t = Transformer.Builder(ctx)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(kodierer)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, result: ExportResult) {
                        weiter(try { aus.readBytes() } catch (_: Exception) { null })
                    }

                    override fun onError(composition: Composition, result: ExportResult, exception: ExportException) {
                        weiter(null)
                    }
                })
                .build()
            val stueck = EditedMediaItem.Builder(MediaItem.fromUri(ein.toURI().toString()))
                .setEffects(Effects(listOf(), listOf(Presentation.createForHeight(STUFEN[i]))))
                .build()
            t.start(stueck, aus.absolutePath)
        } catch (_: Exception) {
            aus.delete()
            fertig(null)
        }
    }
}
