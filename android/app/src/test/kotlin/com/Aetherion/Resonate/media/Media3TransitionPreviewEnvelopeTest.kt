package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3TransitionPreviewEnvelopeTest {
    @Test
    fun breakdownDropHoldsOutgoingDeckUntilDropWindow() {
        val start = Media3TransitionPreviewEnvelope.gains("breakdownDrop", 0.0)
        val midpoint = Media3TransitionPreviewEnvelope.gains("breakdownDrop", 0.55)
        assertEquals(1.0, start.outgoing, 0.000001)
        assertEquals(0.0, start.incoming, 0.000001)
        assertEquals(1.0, midpoint.outgoing, 0.000001)
        assertEquals(0.0, midpoint.incoming, 0.000001)
    }

    @Test
    fun breakdownDropCompletesWithIncomingDeckOnly() {
        val end = Media3TransitionPreviewEnvelope.gains("breakdownDrop", 1.0)
        assertEquals(0.0, end.outgoing, 0.000001)
        assertEquals(1.0, end.incoming, 0.000001)
    }

    @Test
    fun unsupportedStrategiesUseEqualPowerFallback() {
        val midpoint = Media3TransitionPreviewEnvelope.gains("phraseBlend", 0.5)
        assertEquals(midpoint.outgoing, midpoint.incoming, 0.000001)
        assertEquals(1.0, midpoint.outgoing * midpoint.outgoing + midpoint.incoming * midpoint.incoming, 0.000001)
    }

    @Test
    fun referencePreviewUsesTheSelectedCrossfadeCurve() {
        val expectedIncoming = mapOf(
            "linear" to 0.5,
            "ease_in" to 0.25,
            "ease_out" to 0.75,
            "ease_in_out" to 0.5,
            "equal_power" to kotlin.math.sqrt(0.5),
        )
        for ((curve, incoming) in expectedIncoming) {
            val midpoint = Media3TransitionPreviewEnvelope.gains(
                "phraseBlend", 0.5, crossfadeCurve = curve,
            )
            assertEquals(incoming, midpoint.incoming, 0.00001)
            if (curve == "equal_power") {
                assertEquals(1.0, midpoint.outgoing * midpoint.outgoing +
                    midpoint.incoming * midpoint.incoming, 0.00001)
            } else {
                assertEquals(1.0, midpoint.outgoing + midpoint.incoming, 0.00001)
            }
        }
    }

    @Test
    fun breakdownDropKeepsItsDedicatedEnvelopeRegardlessOfGlobalCurve() {
        val midpoint = Media3TransitionPreviewEnvelope.gains(
            "breakdownDrop", 0.55, crossfadeCurve = "linear",
        )
        assertEquals(1.0, midpoint.outgoing, 0.000001)
        assertEquals(0.0, midpoint.incoming, 0.000001)
    }

    @Test
    fun progressIsClampedAndNonFiniteProgressStartsSafely() {
        assertEquals(
            Media3TransitionPreviewEnvelope.gains("breakdownDrop", 0.0),
            Media3TransitionPreviewEnvelope.gains("breakdownDrop", Double.NaN),
        )
        assertEquals(
            Media3TransitionPreviewEnvelope.gains("breakdownDrop", 1.0),
            Media3TransitionPreviewEnvelope.gains("breakdownDrop", 2.0),
        )
    }
    @Test
    fun singleTrackModesDoNotWaitForTheUnselectedDeck() {
        assertTrue(Media3TransitionPreviewEnvelope.requiredDecksReady("outgoing", true, false))
        assertTrue(Media3TransitionPreviewEnvelope.requiredDecksReady("incoming", false, true))
        assertFalse(Media3TransitionPreviewEnvelope.requiredDecksReady("transition", true, false))
        assertTrue(Media3TransitionPreviewEnvelope.requiredDecksReady("transition", true, true))
        assertFalse(Media3TransitionPreviewEnvelope.requiredDecksReady("invalid", true, true))
    }

    @Test
    fun singleTrackModesKeepOnlyTheSelectedDeckAudible() {
        val outgoing = Media3TransitionPreviewEnvelope.gains("breakdownDrop", 0.4, "outgoing")
        val incoming = Media3TransitionPreviewEnvelope.gains("breakdownDrop", 0.4, "incoming")
        assertEquals(1.0, outgoing.outgoing, 0.000001)
        assertEquals(0.0, outgoing.incoming, 0.000001)
        assertEquals(0.0, incoming.outgoing, 0.000001)
        assertEquals(1.0, incoming.incoming, 0.000001)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsUnknownPreviewMode() {
        Media3TransitionPreviewEnvelope.gains("safeCrossfade", 0.5, "both")
    }

    @Test
    fun previewClockFreezesWhilePausedAndResumesFromTheSameOffset() {
        val clock = Media3TransitionPreviewClock(10_000L)
        clock.start(1_000L)
        assertEquals(2_500L, clock.position(3_500L))
        assertTrue(clock.pause(3_500L))
        assertEquals(2_500L, clock.position(8_000L))
        assertTrue(clock.resume(8_000L))
        assertEquals(4_000L, clock.position(9_500L))
    }

    @Test
    fun previewClockSeekUsesClipRelativeOffsetAndPreservesPauseState() {
        val clock = Media3TransitionPreviewClock(10_000L)
        clock.start(100L)
        clock.seek(6_000L, 1_000L)
        assertEquals(6_500L, clock.position(1_500L))
        assertTrue(clock.pause(1_500L))
        clock.seek(2_000L, 2_000L)
        assertEquals(2_000L, clock.position(20_000L))
        assertTrue(clock.resume(20_000L))
        assertEquals(2_500L, clock.position(20_500L))
    }

    @Test
    fun previewClockClampsSeekAndElapsedTimeToDuration() {
        val clock = Media3TransitionPreviewClock(5_000L)
        clock.start(0L)
        assertEquals(5_000L, clock.seek(9_000L, 1_000L))
        assertTrue(clock.isComplete(1_000L))
        assertEquals(1.0, clock.progress(1_000L), 0.000001)
        assertFalse(clock.resume(2_000L))
    }

    @Test(expected = IllegalArgumentException::class)
    fun previewClockRejectsNegativeSeek() {
        Media3TransitionPreviewClock(5_000L).seek(-1L, 0L)
    }
}
