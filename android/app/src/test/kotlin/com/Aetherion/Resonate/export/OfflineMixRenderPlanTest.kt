package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Test

class OfflineMixRenderPlanTest {
    @Test
    fun parsesValidatedTimelineIntoRendererTransitions() {
        val plan = OfflineMixRenderPlan.fromJson(validPlan())
        assertEquals(44_100, plan.sampleRate)
        assertEquals(18L, plan.totalFrames)
        assertEquals(2, plan.tracks.size)
        assertEquals(1, plan.rendererTransitions().size)
        val transition = plan.rendererTransitions().single()
        assertEquals(8L, transition.outputStartFrame)
        assertEquals(2L, transition.durationFrames)
        assertEquals(8L, transition.outgoingSourceStartFrame)
        assertEquals(0L, transition.incomingSourceStartFrame)
    }

    @Test
    fun preservesSelectedCrossfadeCurveAndDefaultsLegacyPlansToEqualPower() {
        val legacy = OfflineMixRenderPlan.fromJson(validPlan())
        assertEquals("equal_power", legacy.transitions.single().crossfadeCurve)
        assertEquals("equal_power", legacy.rendererTransitions().single().crossfadeCurve)

        val selected = OfflineMixRenderPlan.fromJson(
            validPlan().replace(
                "\"incomingSourceStartFrame\":0}",
                "\"incomingSourceStartFrame\":0,\"crossfadeCurve\":\"ease_in_out\"}",
            ),
        )
        assertEquals("ease_in_out", selected.transitions.single().crossfadeCurve)
        assertEquals("ease_in_out", selected.rendererTransitions().single().crossfadeCurve)
    }

    @Test
    fun rejectsUnknownCrossfadeCurveAtNativeBoundary() {
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"crossfadeCurve\":\"spring\"}",
        ))
    }

    @Test
    fun acceptsNonZeroFirstTrackSourceCueAtOutputOrigin() {
        val raw = validPlan()
            .replace("\"totalFrames\": 18", "\"totalFrames\": 16")
            .replace(
                "\"outputStartFrame\":0,\"sourceStartFrame\":0,\"sourceEndFrame\":10",
                "\"outputStartFrame\":0,\"sourceStartFrame\":2,\"sourceEndFrame\":10",
            )
            .replace("\"outputStartFrame\":8", "\"outputStartFrame\":6")
        val plan = OfflineMixRenderPlan.fromJson(raw)

        assertEquals(2L, plan.tracks.first().sourceStartFrame)
        assertEquals(6L, plan.transitions.single().outputStartFrame)
        assertEquals(8L, plan.transitions.single().outgoingSourceStartFrame)
    }

    @Test
    fun preservesEnqueueTimeDspSettingsSnapshot() {
        val raw = validPlan().replace(
            "\"totalFrames\": 18,",
            "\"totalFrames\": 18,\"dspSettings\":{\"version\":7,\"eqEnabled\":true,\"preampDb\":-2.0},",
        )
        val plan = OfflineMixRenderPlan.fromJson(raw)
        val settings = org.json.JSONObject(plan.dspSettingsJson)
        assertEquals(7, settings.getInt("version"))
        assertEquals(true, settings.getBoolean("eqEnabled"))
        assertEquals(-2.0, settings.getDouble("preampDb"), 0.0)
    }

    @Test
    fun rejectsNonObjectDspSettingsSnapshot() {
        assertInvalid(validPlan().replace(
            "\"totalFrames\": 18,",
            "\"totalFrames\": 18,\"dspSettings\":[],",
        ))
    }

    @Test
    fun acceptsThreeTrackTimelineWithIncomingOverlapConsumedBeforeNextCue() {
        val plan = OfflineMixRenderPlan.fromJson(
            """
            {
              "sampleRate": 44100,
              "totalFrames": 360,
              "tracks": [
                {"songId":"a","sourceUri":"content://media/a","durationFrames":180,
                 "outputStartFrame":0,"sourceStartFrame":0,"sourceEndFrame":180},
                {"songId":"b","sourceUri":"content://media/b","durationFrames":188,
                 "outputStartFrame":176,"sourceStartFrame":5,"sourceEndFrame":188},
                {"songId":"c","sourceUri":"content://media/c","durationFrames":180,
                 "outputStartFrame":180,"sourceStartFrame":0,"sourceEndFrame":180}
              ],
              "transitions": [
                {"outgoingSongId":"a","incomingSongId":"b","outputStartFrame":176,
                 "durationFrames":4,"outgoingSourceStartFrame":176,"incomingSourceStartFrame":5},
                {"outgoingSongId":"b","incomingSongId":"c","outputStartFrame":180,
                 "durationFrames":4,"outgoingSourceStartFrame":9,"incomingSourceStartFrame":0}
              ]
            }
            """.trimIndent(),
        )

        assertEquals(2, plan.transitions.size)
        assertEquals(9L, plan.transitions[1].outgoingSourceStartFrame)
        assertEquals(180L, plan.transitions[1].outputStartFrame)
    }

    @Test
    fun parsesAndPreservesMultipleValidatedSfxCues() {
        val raw = validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[" +
                "{\"assetId\":\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\"," +
                "\"assetPath\":\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\"," +
                "\"outputFrame\":9,\"gain\":0.10,\"fadeInMs\":120,\"fadeOutMs\":180}," +
                "{\"assetId\":\"whooshes-whoosh-medium-medium-f044a68bb4\"," +
                "\"assetPath\":\"assets/sfx/catalog/whooshes/whooshes-whoosh-medium-medium-f044a68bb4.wav\"," +
                "\"outputFrame\":9,\"gain\":0.08}]}",
        )
        val cues = OfflineMixRenderPlan.fromJson(raw).transitions.single().sfxCues
        assertEquals(2, cues.size)
        assertEquals("reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b", cues[0].assetId)
        assertEquals(9L, cues[0].outputFrame)
        assertEquals(0.10, cues[0].gain, 0.0)
        assertEquals(120, cues[0].fadeInMs)
        assertEquals(180, cues[0].fadeOutMs)
        assertEquals("whooshes-whoosh-medium-medium-f044a68bb4", cues[1].assetId)
        assertEquals(0.08, cues[1].gain, 0.0)
    }

    @Test
    fun acceptsSfxCueAtExactTransitionStartFrame() {
        val raw = validPlan().replace(
            """"incomingSourceStartFrame":0}""",
            """"incomingSourceStartFrame":0,"sfxCues":[{"assetId":"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b","assetPath":"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav","outputFrame":8,"gain":0.10}]}""",
        )
        val cue = OfflineMixRenderPlan.fromJson(raw).transitions.single().sfxCues.single()
        assertEquals(8L, cue.outputFrame)
        assertEquals(0.10, cue.gain, 0.0)
        assertEquals(0, cue.fadeInMs)
        assertEquals(0, cue.fadeOutMs)
    }

    @Test
    fun rejectsUnapprovedOrOutOfWindowSfxCueMetadata() {
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[{\"assetId\":\"not-approved\",\"assetPath\":\"assets/sfx/catalog/whooshes/unknown.wav\",\"outputFrame\":9,\"gain\":0.10}]}",
        ))
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[{\"assetId\":\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\",\"assetPath\":\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\",\"outputFrame\":10,\"gain\":0.10}]}",
        ))
    }

    @Test
    fun rejectsNegativeSfxFadeDuration() {
        assertInvalid(validPlan().replace(
            "\\"incomingSourceStartFrame\\":0}",
            "\\"incomingSourceStartFrame\\":0,\\"sfxCues\\":[{\\"assetId\\":\\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\\",\\"assetPath\\":\\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\\",\\"outputFrame\\":9,\\"gain\\":0.10,\\"fadeInMs\\":-1}]}",
        ))
    }

    @Test
    fun rejectsFadeEnvelopeLongerThanApprovedAssetDuration() {
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[{\"assetId\":\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\",\"assetPath\":\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\",\"outputFrame\":9,\"gain\":0.10,\"fadeInMs\":6000,\"fadeOutMs\":6000}]}",
        ))
    }

    @Test
    fun rejectsFloatingPointSfxCueFrames() {
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[{\"assetId\":\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\",\"assetPath\":\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\",\"outputFrame\":9.0,\"gain\":0.10}]}",
        ))
    }

    @Test
    fun enforcesPerTransitionSfxCueLimit() {
        val cue = "{\"assetId\":\"reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b\",\"assetPath\":\"assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav\",\"outputFrame\":9,\"gain\":0.10}"
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"sfxCues\":[" +
                listOf(cue, cue, cue, cue, cue).joinToString(",") + "]}",
        ))
    }

    @Test
    fun parsesAndPreservesValidatedIncomingBassDuck() {
        val raw = validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"bassDuckAmount\":0.35,\"bassDuckDurationFrames\":1}",
        )
        val transition = OfflineMixRenderPlan.fromJson(raw).rendererTransitions().single()
        assertEquals(0.35, transition.bassDuckAmount!!, 0.0)
        assertEquals(1L, transition.bassDuckDurationFrames)
    }

    @Test
    fun rejectsInvalidIncomingBassDuckParameters() {
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"bassDuckAmount\":1.5,\"bassDuckDurationFrames\":1}",
        ))
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"bassDuckAmount\":0.35,\"bassDuckDurationFrames\":3}",
        ))
        assertInvalid(validPlan().replace(
            "\"incomingSourceStartFrame\":0}",
            "\"incomingSourceStartFrame\":0,\"bassDuckAmount\":0.35,\"bassDuckDurationFrames\":1.5}",
        ))
    }

    @Test
    fun rejectsTransitionWhoseTrackIdentityDoesNotMatchOrder() {
        assertInvalid(validPlan().replace("\"incomingSongId\":\"b\"", "\"incomingSongId\":\"not-track-b\""))
    }

    @Test
    fun rejectsTransitionThatExceedsPreparedSourceWindow() {
        assertInvalid(validPlan().replace("\"durationFrames\":2", "\"durationFrames\":20"))
    }

    @Test
    fun rejectsIncomingPlacementThatDoesNotMatchTransitionOutput() {
        assertInvalid(validPlan().replace("\"outputStartFrame\":8,\"sourceStartFrame\"", "\"outputStartFrame\":9,\"sourceStartFrame\""))
    }

    @Test
    fun rejectsFloatingPointFrameValuesInsteadOfSilentlyRoundingLargeIntegers() {
        assertInvalid(validPlan().replace("\"totalFrames\": 18", "\"totalFrames\": 18.0"))
        assertInvalid(validPlan().replace("\"totalFrames\": 18", "\"totalFrames\": 9007199254740992.0"))
    }

    @Test
    fun rejectsUnsupportedSampleRatesAtNativeBoundary() {
        assertInvalid(validPlan().replace("\"sampleRate\": 44100", "\"sampleRate\": 96000"))
    }

    @Test
    fun rejectsNetworkAndDuplicateTrackSources() {
        assertInvalid(validPlan().replace("content://media/a", "https://example.invalid/a.mp3"))
        assertInvalid(validPlan().replace("\"songId\":\"b\"", "\"songId\":\"a\""))
    }

    private fun assertInvalid(raw: String) {
        try {
            OfflineMixRenderPlan.fromJson(raw)
            throw AssertionError("Expected invalid render plan to be rejected.")
        } catch (_: IllegalArgumentException) {
            // Expected validation failure.
        }
    }

    private fun validPlan() = """
        {
          "sampleRate": 44100,
          "totalFrames": 18,
          "tracks": [
            {"songId":"a","sourceUri":"content://media/a","durationFrames":10,
             "outputStartFrame":0,"sourceStartFrame":0,"sourceEndFrame":10},
            {"songId":"b","sourceUri":"file:///music/b.mp3","durationFrames":10,
             "outputStartFrame":8,"sourceStartFrame":0,"sourceEndFrame":10}
          ],
          "transitions": [
            {"outgoingSongId":"a","incomingSongId":"b","outputStartFrame":8,
             "durationFrames":2,"outgoingSourceStartFrame":8,"incomingSourceStartFrame":0}
          ]
        }
    """.trimIndent()
}
