package com.Aetherion.Resonate

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class BackupProgressPreferencePolicyTest {
    @Test
    fun weeklyProgressSnapshotIncludesPerTrackResumePositions() {
        val selected = BackupProgressPreferencePolicy.collect(
            mapOf(
                "flutter.playback_resume_position_ms" to 125_000L,
                "flutter.playback_resume_song_id" to "song-42",
                "flutter.playback_resume_map_v1" to """{"song-42":125000}""",
                "flutter.playback_queue_song_ids" to setOf("song-42", "song-43"),
                "flutter.media_library_folder_uri" to "content://device/music",
                "flutter.unreviewed_preference" to true,
            ),
        )

        assertEquals(125_000L, selected["playback_resume_position_ms"])
        assertEquals("song-42", selected["playback_resume_song_id"])
        assertEquals("""{"song-42":125000}""", selected["playback_resume_map_v1"])
        assertEquals(setOf("song-42", "song-43"), selected["playback_queue_song_ids"])
        assertFalse(selected.containsKey("media_library_folder_uri"))
        assertFalse(selected.containsKey("unreviewed_preference"))
    }

    @Test
    fun absentProgressValuesAreOmitted() {
        assertEquals(
            emptyMap<String, Any>(),
            BackupProgressPreferencePolicy.collect(emptyMap<String, Any>()),
        )
    }
}
