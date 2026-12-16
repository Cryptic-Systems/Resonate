package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioFormatRecognitionPolicyTest {
    @Test
    fun recognizesCommonAndUnusualAudioExtensionsCaseInsensitively() {
        listOf("track.MP3", "album.flac", "disc.dsf", "disc.dff", "song.wv", "song.tta", "recording.caf", "mix.eac3", "track.mka", "book.m4b").forEach { name ->
            assertTrue("Expected $name to be discovered", AudioFormatRecognitionPolicy.isRecognized(name, "application/octet-stream"))
        }
    }

    @Test
    fun audioMimeTypeIsAcceptedEvenWithoutKnownExtension() {
        assertTrue(AudioFormatRecognitionPolicy.isRecognized("recording.custom", " Audio/X-Unknown "))
    }

    @Test
    fun unrelatedDocumentsAndVideoFilesAreNotClassifiedAsAudio() {
        assertFalse(AudioFormatRecognitionPolicy.isRecognized("notes.pdf", "application/pdf"))
        assertFalse(AudioFormatRecognitionPolicy.isRecognized("movie.mp4", "video/mp4"))
        assertFalse(AudioFormatRecognitionPolicy.isRecognized("clip.3gp", "video/3gpp"))
        assertFalse(AudioFormatRecognitionPolicy.isRecognized("movie.rm", "application/vnd.rn-realmedia"))
        assertFalse(AudioFormatRecognitionPolicy.isRecognized("archive.zip", null))
    }
}
