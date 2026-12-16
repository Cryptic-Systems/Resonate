package com.Aetherion.Resonate.export

import android.media.AudioFormat
import org.junit.Assert.*
import org.junit.Test

class OfflineDecodePolicyTest {
    @Test
    fun acceptsOnlyLocalOrDocumentAudioSources() {
        assertTrue(OfflineDecodePolicy.supportsScheme("content"))
        assertTrue(OfflineDecodePolicy.supportsScheme("file"))
        assertTrue(OfflineDecodePolicy.supportsScheme("android.resource"))
        assertFalse(OfflineDecodePolicy.supportsScheme("https"))
        assertFalse(OfflineDecodePolicy.supportsScheme("rtsp"))
    }

    @Test
    fun acceptsOnlyBoundedPcm16MonoOrStereoFormats() {
        assertTrue(OfflineDecodePolicy.supportsPcm(44_100, 2, AudioFormat.ENCODING_PCM_16BIT))
        assertTrue(OfflineDecodePolicy.supportsPcm(48_000, 1, AudioFormat.ENCODING_PCM_16BIT))
        assertFalse(OfflineDecodePolicy.supportsPcm(7_999, 2, AudioFormat.ENCODING_PCM_16BIT))
        assertFalse(OfflineDecodePolicy.supportsPcm(192_001, 2, AudioFormat.ENCODING_PCM_16BIT))
        assertFalse(OfflineDecodePolicy.supportsPcm(48_000, 6, AudioFormat.ENCODING_PCM_16BIT))
        assertFalse(OfflineDecodePolicy.supportsPcm(48_000, 2, AudioFormat.ENCODING_PCM_FLOAT))
    }
}
