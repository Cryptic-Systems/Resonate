package com.Aetherion.Resonate.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3CanonicalDeckBindingPolicyTest {
    @Test
    fun acceptsOnlyTheCanonicalDeckOccurrence() {
        assertTrue(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "incoming",
                controllerUri = "file:///music/incoming.mp3",
                controllerIndex = 3,
                controllerPositionMs = 12_000L,
                activeDeckMediaId = "incoming",
                activeDeckUri = "file:///music/incoming.mp3",
                activeDeckIndex = 3,
                activeDeckPositionMs = 12_200L,
            ),
        )
    }

    @Test
    fun rejectsAControllerStillBoundToTheOutgoingDeck() {
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "outgoing",
                controllerUri = "file:///music/outgoing.mp3",
                controllerIndex = 2,
                controllerPositionMs = 178_000L,
                activeDeckMediaId = "incoming",
                activeDeckUri = "file:///music/incoming.mp3",
                activeDeckIndex = 3,
                activeDeckPositionMs = 12_200L,
            ),
        )
    }

    @Test
    fun rejectsARepeatedMediaIdAtTheWrongQueueOccurrence() {
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "same-track",
                controllerUri = "file:///music/same-track.mp3",
                controllerIndex = 1,
                controllerPositionMs = 3_000L,
                activeDeckMediaId = "same-track",
                activeDeckUri = "file:///music/same-track.mp3",
                activeDeckIndex = 4,
                activeDeckPositionMs = 3_100L,
            ),
        )
    }

    @Test
    fun rejectsAStalePositionWhenTrackIdentityIsRepeated() {
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "same-track",
                controllerUri = "file:///music/same-track.mp3",
                controllerIndex = 3,
                controllerPositionMs = 178_000L,
                activeDeckMediaId = "same-track",
                activeDeckUri = "file:///music/same-track.mp3",
                activeDeckIndex = 3,
                activeDeckPositionMs = 400L,
            ),
        )
    }

    @Test
    fun handlesAnEmptyCanonicalQueueWithoutGuessing() {
        assertTrue(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = null,
                controllerUri = null,
                controllerIndex = -1,
                controllerPositionMs = 0L,
                activeDeckMediaId = null,
                activeDeckUri = null,
                activeDeckIndex = -1,
                activeDeckPositionMs = 0L,
            ),
        )
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "stale",
                controllerUri = "file:///music/stale.mp3",
                controllerIndex = 0,
                controllerPositionMs = 0L,
                activeDeckMediaId = null,
                activeDeckUri = null,
                activeDeckIndex = -1,
                activeDeckPositionMs = 0L,
            ),
        )
    }
}
