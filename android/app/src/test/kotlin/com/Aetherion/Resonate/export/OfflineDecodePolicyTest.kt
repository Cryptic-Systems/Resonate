package com.Aetherion.Resonate.export

import android.media.AudioFormat
import android.net.Uri
import org.junit.Assert.*
import org.junit.Test

class OfflineDecodePolicyTest {
    @Test
    fun acceptsOnlyLocalOrDocumentAudioSources() {
        assertTrue(OfflineDecodePolicy.supportsUri(Uri.parse("content://media/external/audio/1")))
        assertTrue(OfflineDecodePolicy.supportsUri(Uri.parse("file:///storage/music/song.flac")))
        assertTrue(OfflineDecodePolicy.supportsUri(Uri.parse("android.resource://com.example/raw/song")))
        assertFalse(OfflineDecodePolicy.supportsUri(Uri.parse("https://example.com/song.mp3")))
        assertFalse(OfflineDecodePolicy.supportsUri(Uri.parse("rtsp://example.com/live")))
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
