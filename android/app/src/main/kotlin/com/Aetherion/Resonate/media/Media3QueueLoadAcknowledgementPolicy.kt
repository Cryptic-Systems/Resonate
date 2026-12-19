package com.Aetherion.Resonate.media

/** Pure acknowledgement rule for queue loads across MediaSession player rebinding. */
internal object Media3QueueLoadAcknowledgementPolicy {
    fun isAcknowledged(
        initialEventRevision: Long,
        currentEventRevision: Long,
        currentMediaId: String?,
        expectedMediaId: String,
        currentUri: String?,
        expectedUri: String?,
        currentIndex: Int,
        expectedIndex: Int,
    ): Boolean =
        currentEventRevision > initialEventRevision &&
            currentMediaId == expectedMediaId &&
            currentUri == expectedUri &&
            currentIndex == expectedIndex
}
