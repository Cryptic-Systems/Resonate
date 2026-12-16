package com.Aetherion.Resonate.export

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflinePcmNormalizerTest {
    @Test
    fun preservesStereoSamplesAcrossDecoderBlockBoundaries() {
        val normalizer = OfflinePcmNormalizer(48_000, 2, 48_000)

        val first = normalizer.process(shortArrayOf(100, -100, 1_000, -1_000))
        val second = normalizer.process(shortArrayOf(2_000, -2_000, 3_000, -3_000))
        val final = normalizer.finish()

        assertArrayEquals(
            shortArrayOf(100, -100, 1_000, -1_000, 2_000, -2_000, 3_000, -3_000),
            first + second + final,
        )
    }

    @Test
    fun convertsMonoToStereoAndUpsamplesWithContinuousFiltering() {
        val normalizer = OfflinePcmNormalizer(24_000, 1, 48_000)

        val output = normalizer.process(shortArrayOf(0, 1_000, 2_000)) + normalizer.finish()

        assertEquals(6 * 2, output.size)
        for (frame in 0 until output.size / 2) {
            assertEquals(output[frame * 2], output[frame * 2 + 1])
        }
        assertTrue(output.any { it > 0 })
    }

    @Test
    fun downsamplesWithRoundedDurationPreservingFrameCount() {
        val normalizer = OfflinePcmNormalizer(48_000, 1, 24_000)

        val output = normalizer.process(shortArrayOf(0, 1_000, 2_000, 3_000, 4_000)) + normalizer.finish()

        assertEquals(3 * 2, output.size)
        assertTrue(output.any { it > 0 })
        for (frame in 0 until output.size / 2) {
            assertEquals(output[frame * 2], output[frame * 2 + 1])
        }
    }

    @Test
    fun retainsSilenceAndNeverExceedsPcm16Bounds() {
        val silence = OfflinePcmNormalizer(44_100, 2, 48_000)
        assertArrayEquals(ShortArray(8), silence.process(ShortArray(8)) + silence.finish())

        val extremes = OfflinePcmNormalizer(48_000, 1, 48_000)
        val output = extremes.process(shortArrayOf(Short.MIN_VALUE, Short.MAX_VALUE)) + extremes.finish()
        assertArrayEquals(
            shortArrayOf(Short.MIN_VALUE, Short.MIN_VALUE, Short.MAX_VALUE, Short.MAX_VALUE),
            output,
        )
    }

    @Test
    fun suppressesAboveNyquistToneWhenDownsampling() {
        val normalizer = OfflinePcmNormalizer(48_000, 1, 8_000)
        val source = ShortArray(4_800) { index -> if (index % 2 == 0) 20_000 else -20_000 }
        val output = normalizer.process(source) + normalizer.finish()

        assertEquals(800 * 2, output.size)
        val steadyState = output.drop(100 * 2).dropLast(100 * 2)
        val meanAbsolute = steadyState.map { kotlin.math.abs(it.toInt()) }.average()
        assertTrue("Out-of-band tone should be strongly attenuated: $meanAbsolute", meanAbsolute < 250.0)
    }

    @Test
    fun preservesDcLevelAcrossRateConversion() {
        val normalizer = OfflinePcmNormalizer(44_100, 1, 48_000)
        val source = ShortArray(4_410) { 7_000 }
        val output = normalizer.process(source) + normalizer.finish()

        assertEquals(4_800 * 2, output.size)
        val steadyState = output.drop(100 * 2).dropLast(100 * 2)
        assertTrue(steadyState.all { kotlin.math.abs(it.toInt() - 7_000) < 20 })
    }

    @Test
    fun rejectsPartialFramesAndInputAfterFinish() {
        val normalizer = OfflinePcmNormalizer(48_000, 2, 48_000)
        assertThrows(IllegalArgumentException::class.java) {
            normalizer.process(shortArrayOf(1, 2, 3))
        }
        normalizer.finish()
        assertThrows(IllegalStateException::class.java) {
            normalizer.process(shortArrayOf(1, 2))
        }
    }

    @Test
    fun finishIsIdempotent() {
        val normalizer = OfflinePcmNormalizer(48_000, 1, 48_000)
        normalizer.process(shortArrayOf(10, 20))
        assertEquals(2, normalizer.finish().size)
        assertEquals(0, normalizer.finish().size)
    }
    @Test
    fun outputIsIndependentOfDecoderBlockPartitioning() {
        val source = ShortArray(513 * 2) { index ->
            ((index * 97) % 60_001 - 30_000).toShort()
        }

        fun render(blockFrames: Int): ShortArray {
            val normalizer = OfflinePcmNormalizer(44_100, 2, 48_000)
            val chunks = mutableListOf<ShortArray>()
            var frameOffset = 0
            while (frameOffset < source.size / 2) {
                val count = minOf(blockFrames, source.size / 2 - frameOffset)
                val start = frameOffset * 2
                chunks += normalizer.process(source.copyOfRange(start, start + count * 2))
                frameOffset += count
            }
            chunks += normalizer.finish()
            return chunks.fold(ShortArray(0)) { acc, chunk -> acc + chunk }
        }

        assertArrayEquals(render(1), render(17))
        assertArrayEquals(render(1), render(128))
        assertArrayEquals(render(1), render(513))
    }

    @Test
    fun shortDownsampledTracksRespectRoundedDurationFrameBudget() {
        val normalizer = OfflinePcmNormalizer(22_050, 1, 8_000)
        val output = normalizer.process(shortArrayOf(0, 1_000, 2_000, 3_000)) + normalizer.finish()

        // round(4 * 8000 / 22050) = 1 output frame.
        assertEquals(2, output.size)
        assertArrayEquals(shortArrayOf(0, 0), output)
    }

    @Test
    fun downsampleOutputBudgetIsIndependentOfBlockPartitioning() {
        val source = ShortArray(97) { (it * 311 - 12_000).toShort() }

        fun render(blockFrames: Int): ShortArray {
            val normalizer = OfflinePcmNormalizer(22_050, 1, 8_000)
            val chunks = mutableListOf<ShortArray>()
            var offset = 0
            while (offset < source.size) {
                val count = minOf(blockFrames, source.size - offset)
                chunks += normalizer.process(source.copyOfRange(offset, offset + count))
                offset += count
            }
            chunks += normalizer.finish()
            return chunks.fold(ShortArray(0)) { acc, chunk -> acc + chunk }
        }

        assertArrayEquals(render(1), render(3))
        assertArrayEquals(render(1), render(16))
        assertArrayEquals(render(1), render(97))
    }

}
