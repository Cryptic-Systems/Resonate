package com.Aetherion.Resonate.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3AutomaticDjLoopPolicyTest {
    @Test
    fun automaticRepeatCountIsStrictlyBounded() {
        assertFalse(Media3AutomaticDjLoopPolicy.isValidRepeatCount(0))
        assertTrue(Media3AutomaticDjLoopPolicy.isValidRepeatCount(1))
        assertTrue(Media3AutomaticDjLoopPolicy.isValidRepeatCount(2))
        assertFalse(Media3AutomaticDjLoopPolicy.isValidRepeatCount(3))
    }

    @Test
    fun automaticRepeatsExhaustAndManualInfiniteLoopRemainsUnchanged() {
        assertTrue(Media3AutomaticDjLoopPolicy.shouldRepeat(1))
        assertTrue(Media3AutomaticDjLoopPolicy.remainingAfterWrap(1) == 0)
        assertFalse(Media3AutomaticDjLoopPolicy.shouldRepeat(0))

        assertTrue(Media3AutomaticDjLoopPolicy.shouldRepeat(null))
        assertTrue(Media3AutomaticDjLoopPolicy.remainingAfterWrap(null) == null)
    }
}
