package com.Aetherion.Resonate

/**
 * Keeps the native WorkManager progress payload aligned with the foreground
 * Dart backup schema. Only explicitly approved learning/playback progress is
 * copied; installation-specific preferences remain excluded.
 */
internal object BackupProgressPreferencePolicy {
    private val preferenceKeys = listOf(
        "intelligence_listening_patterns_v1",
        "intelligence_pattern_learned_events_v1",
        "intelligence_listening_states_v1",
        "companion_decision_log_v1",
        "eq_lean_song_v1",
        "eq_lean_artist_v1",
        "resonate_dj_hot_cues_v2",
        "resonate_dj_cue_points_v1",
        "dj_transition_memory_v2",
        "dj_transition_memory_v1",
        "dj_transition_pair_presets_v1",
        "intelligence_feedback",
        "intelligence_avoided_artists",
        "intelligence_generated_mix_memory_v1",
        "intelligence_long_mix_memory_v1",
        "intelligence_seek_memory_v1",
        "playback_queue_song_ids",
        "playback_queue_index",
        "playback_resume_position_ms",
        "playback_resume_song_id",
        "playback_resume_map_v1",
        "last_queue_song_ids",
        "last_queue_index",
        "last_queue_saved_at",
    )

    fun collect(preferences: Map<String, *>): Map<String, Any> {
        val selected = linkedMapOf<String, Any>()
        for (key in preferenceKeys) {
            val value = preferences["flutter.$key"] ?: continue
            selected[key] = value
        }
        return selected
    }
}
