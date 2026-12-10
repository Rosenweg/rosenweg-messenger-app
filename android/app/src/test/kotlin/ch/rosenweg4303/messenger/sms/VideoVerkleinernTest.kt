// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VideoVerkleinernTest {
    @Test
    fun bitrateAusGrenzeUndLaenge() {
        // 300 KB, 10 s: 300*1024*8*0.85/10 = 208 896 bit/s, minus 64 000 fuer den Ton
        assertEquals(144_896, VideoVerkleinern.bildBitrate(307_200, 10_000))
        // 200 KB, 60 s: fuer das Bild bleibt zu wenig
        assertNull(VideoVerkleinern.bildBitrate(204_800, 60_000))
        assertNull(VideoVerkleinern.bildBitrate(204_800, 0))
        // grosse Grenze: hoechstens 2 Mbit/s
        assertEquals(2_000_000, VideoVerkleinern.bildBitrate(50_000_000, 5_000))
    }
}
