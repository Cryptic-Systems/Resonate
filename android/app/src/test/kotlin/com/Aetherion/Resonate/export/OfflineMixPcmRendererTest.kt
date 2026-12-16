package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixPcmRendererTest {
    @Test
    fun rendersSingleSectionsAndAdjacentCrossfadeInTimelineOrder() {
        val firstFile = File.createTempFile("resonate-render-a-", ".pcm")
        val secondFile = File.createTempFile("resonate-render-b-", ".pcm")
        try {
            OfflinePcmSpool(firstFile).use { it.appendStereoPcm16(ShortArray(12) { 1_000 }) }
            OfflinePcmSpool(secondFile).use { it.appendStereoPcm16(ShortArray(12) { 2_000 }) }
            val first = openSpool(firstFile)
            val second = openSpool(secondFile)
            try {
                val blocks = mutableListOf<Pair<Long, ShortArray>>()
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(first, second),
                    transitions = listOf(
                        OfflineRenderTransition(
                            outputStartFrame = 2,
                            durationFrames = 2,
                            outgoingSourceStartFrame = 2,
                            incomingSourceStartFrame = 0,
                        ),
                    ),
                    totalFrames = 8,
                    onPcmBlock = { start, samples -> blocks += start to samples },
                )

                assertEquals(OfflineMixPcmRendererTestStatus.COMPLETED, result.status)
                assertEquals(8L, result.renderedFrames)
                assertEquals(listOf(0L, 2L, 4L), blocks.map { it.first })
                assertEquals(1_000.toShort(), blocks[0].second[0])
                assertEquals(1_000.toShort(), blocks[1].second[0])
                assertTrue(blocks[1].second[2] in 2_120..2_122)
                assertEquals(2_000.toShort(), blocks[2].second[0])
            } finally {
                first.close()
                second.close()
            }
        } finally {
            firstFile.delete()
            secondFile.delete()
        }
    }

    @Test
    fun stopsBetweenBlocksWhenCancellationIsRequested() {
        val file = File.createTempFile("resonate-render-cancel-", ".pcm")
        try {
            OfflinePcmSpool(file).use { it.appendStereoPcm16(ShortArray(20) { 500 }) }
            val spool = openSpool(file)
            try {
                var emittedBlocks = 0
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(spool),
                    transitions = emptyList(),
                    totalFrames = 10,
                    shouldContinue = { emittedBlocks == 0 },
                    onPcmBlock = { _, _ -> emittedBlocks++ },
                )
                assertEquals(OfflineMixPcmRendererTestStatus.CANCELLED, result.status)
                assertEquals(2L, result.renderedFrames)
                assertEquals(1, emittedBlocks)
            } finally {
                spool.close()
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun rejectsTrackRangesThatExceedPreparedPcm() {
        val file = File.createTempFile("resonate-render-range-", ".pcm")
        try {
            OfflinePcmSpool(file).use { it.appendStereoPcm16(shortArrayOf(1, 1, 2, 2)) }
            val spool = openSpool(file)
            try {
                val result = OfflineMixPcmRenderer().render(
                    tracks = listOf(spool),
                    transitions = emptyList(),
                    totalFrames = 3,
                    onPcmBlock = { _, _ -> },
                )
                assertEquals(OfflineMixPcmRendererTestStatus.FAILED, result.status)
                assertEquals(0L, result.renderedFrames)
            } finally {
                spool.close()
            }
        } finally {
            file.delete()
        }
    }

    private fun openSpool(file: File): OfflinePcmSpool {
        // The production spool constructor creates/truncates, so the test
        // uses a fresh copy for the read-only render input.
        val copy = File.createTempFile("resonate-render-copy-", ".pcm")
        file.copyTo(copy, overwrite = true)
        return OfflinePcmSpool.openExistingForTest(copy)
    }

    private object OfflineMixPcmRendererTestStatus {
        val COMPLETED = OfflineMixPcmRendererResultStatus.COMPLETED
        val CANCELLED = OfflineMixPcmRendererResultStatus.CANCELLED
        val FAILED = OfflineMixPcmRendererResultStatus.FAILED
    }
}
