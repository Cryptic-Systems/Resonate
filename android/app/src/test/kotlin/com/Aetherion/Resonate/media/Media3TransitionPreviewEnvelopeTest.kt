package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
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
}
