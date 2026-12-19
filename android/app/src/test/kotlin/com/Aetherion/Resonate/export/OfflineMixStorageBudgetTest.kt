package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixStorageBudgetTest {
    private fun plan(sourceFrames: Long = 10_000L, totalFrames: Long = 20_000L) =
        OfflineMixRenderPlan(
            sampleRate = 48_000,
            totalFrames = totalFrames,
            tracks = listOf(
                OfflineMixRenderPlan.Track("a", "content://a", sourceFrames, 0L, 0L, sourceFrames),
                OfflineMixRenderPlan.Track("b", "content://b", sourceFrames, 10_000L, 0L, sourceFrames),
            ),
            transitions = emptyList(),
        )

    @Test
    fun estimateIncludesPreparedPcmThreeMp3CopiesAndReserve() {
        val estimate = OfflineMixStorageBudget.estimate(plan(), 192)
        assertEquals(80_000L, estimate.pcmBytes)
        assertTrue(estimate.mp3Bytes > 0L)
        assertEquals(
            estimate.pcmBytes + estimate.mp3Bytes * 3L + 64L * 1024L * 1024L,
            estimate.requiredFreeBytes,
        )
    }

    @Test
    fun rejectsInsufficientAvailableStorage() {
        val estimate = OfflineMixStorageBudget.estimate(plan(), 192)
        val error = assertThrows(IllegalStateException::class.java) {
            OfflineMixStorageBudget.requireAvailable(plan(), 192, estimate.requiredFreeBytes - 1L)
        }
        assertTrue(error.message!!.contains("Not enough free storage"))
    }

    @Test
    fun reusablePreparedPcmCountsTowardRetryBudget() {
        val estimate = OfflineMixStorageBudget.estimate(plan(), 192)
        OfflineMixStorageBudget.requireAvailable(
            plan(),
            192,
            estimate.requiredFreeBytes - estimate.pcmBytes,
            reusablePcmBytes = estimate.pcmBytes,
        )
    }

    @Test
    fun acceptsPcmCacheLargerThanOneGibibyteWhenDiskBudgetAllowsIt() {
        val large = plan(sourceFrames = (1_073_741_824L / 4L) + 1L)
        val estimate = OfflineMixStorageBudget.estimate(large, 320)

        assertTrue(estimate.pcmBytes > 1_073_741_824L)
        OfflineMixStorageBudget.requireAvailable(
            large,
            320,
            availableBytes = estimate.requiredFreeBytes,
        )
    }

    @Test
    fun rejectsOverflowingStorageEstimates() {
        val enormous = plan(sourceFrames = Long.MAX_VALUE / 4L)
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixStorageBudget.estimate(enormous, 320)
        }
    }
}
