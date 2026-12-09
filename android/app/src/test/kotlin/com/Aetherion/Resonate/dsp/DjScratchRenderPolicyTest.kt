package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DjScratchPcmRingBuffer
import com.aetherion.resonate.dsp.DjScratchControlMailbox
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchRenderPolicyTest {
    private fun pcm16(vararg samples: Int): ByteBuffer =
        ByteBuffer.allocate(samples.size * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN)
            .apply {
                samples.forEach { putShort(it.toShort()) }
                flip()
            }

    private fun samples(buffer: ByteBuffer): List<Int> {
        val copy = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val result = ArrayList<Int>(copy.remaining() / Short.SIZE_BYTES)
        while (copy.remaining() >= Short.SIZE_BYTES) result += copy.short.toInt()
        return result
    }

    private fun command(
        sequence: Long,
        active: Boolean,
        velocity: Double,
        anchorUs: Long,
    ) = DjScratchControlMailbox.Snapshot(
        sequence = sequence,
        generation = 0L,
        mediaId = "track-1",
        active = active,
        velocity = velocity,
        anchorMediaTimeUs = anchorUs,
    )

    @Test
    fun rendersForwardReverseAndHeldPlatterPositionsFromAnchoredPcm() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 32)
        ring.append(pcm16(0, 1_000, 2_000, 3_000, 4_000), 10_000L)
        val live = pcm16(5_000, 6_000)
        ring.append(live, 15_000L)
        val output = ByteBuffer.allocate(live.remaining())

        val forward = DjScratchRenderPolicy()
        assertTrue(forward.render(live, output, ring, command(1L, true, 1.0, 11_000L)))
        assertEquals(listOf(1_000, 2_000), samples(output))

        val reverse = DjScratchRenderPolicy()
        assertTrue(reverse.render(live, output, ring, command(1L, true, -1.0, 13_000L)))
        assertEquals(listOf(3_000, 2_000), samples(output))

        val held = DjScratchRenderPolicy()
        assertTrue(held.render(live, output, ring, command(1L, true, 0.0, 12_000L)))
        assertEquals(listOf(2_000, 2_000), samples(output))
    }

    @Test
    fun exposesCursorMediaTimestampAfterRenderedScratchBlock() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 32)
        ring.append(pcm16(0, 1_000, 2_000, 3_000, 4_000), 10_000L)
        val input = pcm16(5_000, 6_000)
        ring.append(input, 15_000L)
        val output = ByteBuffer.allocate(input.remaining())
        val policy = DjScratchRenderPolicy()

        assertTrue(policy.render(input, output, ring, command(1L, true, 1.0, 12_000L)))
        assertEquals(14_000L, policy.cursorMediaTimeUs(ring))
    }

    @Test
    fun releaseHoldsBufferedPcmAtNormalRateInsteadOfFadingToDecoderAheadInput() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 32)
        ring.append(pcm16(0, 1_000, 2_000, 3_000, 4_000), 10_000L)
        val firstLiveBlock = pcm16(5_000, 6_000)
        ring.append(firstLiveBlock, 15_000L)
        val output = ByteBuffer.allocate(10)
        val policy = DjScratchRenderPolicy()

        assertTrue(policy.render(firstLiveBlock, output, ring, command(1L, true, 1.0, 12_000L)))
        assertEquals(listOf(2_000, 3_000), samples(output))

        // These decoder samples are deliberately far ahead of the scratch cursor.
        val decoderAhead = pcm16(20_000, 21_000, 22_000, 23_000, 24_000)
        ring.append(decoderAhead, 17_000L)
        assertTrue(policy.render(decoderAhead, output, ring, command(2L, false, 1.0, 17_000L)))
        assertEquals(listOf(4_000, 5_000, 6_000, 20_000, 21_000), samples(output))
        assertTrue(policy.isScratchActiveForTest())
        assertTrue(policy.isReleaseHoldForTest())
        assertEquals(19_000L, policy.cursorMediaTimeUs(ring))
    }

    @Test
    fun releaseHoldContinuesAcrossBlocksUntilExplicitGenerationReset() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 32)
        ring.append(pcm16(*IntArray(20) { it * 1_000 }), 0L)
        val first = pcm16(20_000, 21_000)
        ring.append(first, 20_000L)
        val output = ByteBuffer.allocate(8)
        val policy = DjScratchRenderPolicy()
        assertTrue(policy.render(first, output, ring, command(1L, true, -1.0, 15_000L)))
        assertEquals(listOf(15_000, 14_000), samples(output))

        val release = pcm16(22_000, 23_000)
        ring.append(release, 22_000L)
        assertTrue(policy.render(release, output, ring, command(2L, false, 1.0, 22_000L)))
        assertEquals(listOf(13_000, 14_000), samples(output))
        assertTrue(policy.isScratchActiveForTest())

        policy.reset()
        assertFalse(policy.isScratchActiveForTest())
        assertFalse(policy.isReleaseHoldForTest())
        assertEquals(null, policy.cursorMediaTimeUs(ring))
    }

    @Test
    fun forwardLookAheadMissFallsBackAndResumesFromSameCursorWhenPcmArrives() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 16)
        ring.append(pcm16(0, 1_000, 2_000, 3_000), 10_000L)
        val firstLiveBlock = pcm16(4_000, 5_000)
        ring.append(firstLiveBlock, 14_000L)
        val output = ByteBuffer.allocate(firstLiveBlock.remaining())
        val policy = DjScratchRenderPolicy()
        val control = command(1L, true, 1.0, 15_000L)

        assertFalse(policy.render(firstLiveBlock, output, ring, control))
        assertFalse(policy.isScratchActiveForTest())

        val nextLiveBlock = pcm16(6_000, 7_000)
        ring.append(nextLiveBlock, 16_000L)
        assertTrue(policy.render(nextLiveBlock, output, ring, control))
        assertEquals(listOf(5_000, 6_000), samples(output))
        assertTrue(policy.isScratchActiveForTest())
    }

    @Test
    fun releaseCanContinueFromFinalPlatterAnchorWhenTrackWindowMisses() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 32)
        ring.append(pcm16(0, 1_000, 2_000, 3_000, 4_000), 10_000L)
        val decoderAhead = pcm16(20_000, 21_000, 22_000, 23_000)
        ring.append(decoderAhead, 15_000L)
        val output = ByteBuffer.allocate(decoderAhead.remaining())
        val policy = DjScratchRenderPolicy()

        // Track-window rendering owned the active gesture; the rolling policy
        // has not yet been used. Release must seed from the exact final anchor.
        assertTrue(
            policy.renderReleaseFromAnchor(
                decoderAhead, output, ring, command(7L, false, 1.0, 12_000L),
            ),
        )
        assertEquals(listOf(2_000, 3_000, 4_000, 20_000), samples(output))
        assertTrue(policy.isScratchActiveForTest())
        assertTrue(policy.isReleaseHoldForTest())
        assertEquals(16_000L, policy.cursorMediaTimeUs(ring))
    }

    @Test
    fun invalidAnchorAndVelocityFailClosed() {
        val ring = DjScratchPcmRingBuffer(1_000, 1, 8)
        ring.append(pcm16(0, 1_000, 2_000), 10_000L)
        val input = pcm16(3_000)
        val output = ByteBuffer.allocate(input.remaining())
        val policy = DjScratchRenderPolicy()

        assertFalse(policy.render(input, output, ring, command(1L, true, 1.0, 99_000L)))
        assertFalse(policy.isScratchActiveForTest())
        assertFalse(policy.render(input, output, ring, command(2L, true, 8.0, 10_000L)))
        assertFalse(policy.isScratchActiveForTest())
        assertEquals(listOf(3_000), samples(input))
    }
}
