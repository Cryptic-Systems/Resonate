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
                controllerIndex = 3,
                activeDeckMediaId = "incoming",
                activeDeckIndex = 3,
            ),
        )
    }

    @Test
    fun rejectsAControllerStillBoundToTheOutgoingDeck() {
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "outgoing",
                controllerIndex = 2,
                activeDeckMediaId = "incoming",
                activeDeckIndex = 3,
            ),
        )
    }

    @Test
    fun rejectsARepeatedMediaIdAtTheWrongQueueOccurrence() {
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "same-track",
                controllerIndex = 1,
                activeDeckMediaId = "same-track",
                activeDeckIndex = 4,
            ),
        )
    }

    @Test
    fun handlesAnEmptyCanonicalQueueWithoutGuessing() {
        assertTrue(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = null,
                controllerIndex = -1,
                activeDeckMediaId = null,
                activeDeckIndex = -1,
            ),
        )
        assertFalse(
            Media3CanonicalDeckBindingPolicy.matches(
                controllerMediaId = "stale",
                controllerIndex = 0,
                activeDeckMediaId = null,
                activeDeckIndex = -1,
            ),
        )
    }
}
