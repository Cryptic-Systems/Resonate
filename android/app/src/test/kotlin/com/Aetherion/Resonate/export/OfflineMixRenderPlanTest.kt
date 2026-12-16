package com.Aetherion.Resonate.export

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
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
    fun rejectsTransitionWhoseTrackIdentityDoesNotMatchOrder() {
        val root = JSONObject(validPlan())
        val transitions = root.getJSONArray("transitions")
        transitions.getJSONObject(0).put("incomingSongId", "not-track-b")
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixRenderPlan.fromJson(root.toString())
        }
    }

    @Test
    fun rejectsTransitionThatExceedsPreparedSourceWindow() {
        val root = JSONObject(validPlan())
        root.getJSONArray("transitions").getJSONObject(0).put("durationFrames", 20)
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixRenderPlan.fromJson(root.toString())
        }
    }

    @Test
    fun rejectsIncomingPlacementThatDoesNotMatchTransitionOutput() {
        val root = JSONObject(validPlan())
        root.getJSONArray("tracks").getJSONObject(1).put("outputStartFrame", 9)
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixRenderPlan.fromJson(root.toString())
        }
    }

    @Test
    fun rejectsNetworkAndDuplicateTrackSources() {
        val network = JSONObject(validPlan())
        network.getJSONArray("tracks").getJSONObject(0).put("sourceUri", "https://example.invalid/a.mp3")
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixRenderPlan.fromJson(network.toString())
        }
        val duplicate = JSONObject(validPlan())
        duplicate.getJSONArray("tracks").getJSONObject(1).put("songId", "a")
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixRenderPlan.fromJson(duplicate.toString())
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
