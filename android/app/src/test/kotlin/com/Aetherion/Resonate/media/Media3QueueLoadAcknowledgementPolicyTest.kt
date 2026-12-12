package com.Aetherion.Resonate.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3QueueLoadAcknowledgementPolicyTest {
    private fun acknowledged(
        eventRevision: Long = 11L,
        mediaId: String? = "selected",
        uri: String? = "file:///music/selected.mp3",
        index: Int = 2,
    ) = Media3QueueLoadAcknowledgementPolicy.isAcknowledged(
        initialEventRevision = 10L,
        currentEventRevision = eventRevision,
        currentMediaId = mediaId,
        expectedMediaId = "selected",
        currentUri = uri,
        expectedUri = "file:///music/selected.mp3",
        currentIndex = index,
        expectedIndex = 2,
    )

    @Test
    fun requiresAControllerEventAfterTheQueueReplacement() {
        assertFalse(acknowledged(eventRevision = 10L))
        assertTrue(acknowledged(eventRevision = 11L))
    }

    @Test
    fun rejectsAnOldDeckOrDifferentSelectedOccurrence() {
        assertFalse(acknowledged(mediaId = "previous"))
        assertFalse(acknowledged(uri = "file:///music/other.mp3"))
        assertFalse(acknowledged(index = 1))
    }

    @Test
    fun rejectsMissingIdentityRatherThanGuessing() {
        assertFalse(acknowledged(mediaId = null))
        assertFalse(acknowledged(uri = null))
    }
}
