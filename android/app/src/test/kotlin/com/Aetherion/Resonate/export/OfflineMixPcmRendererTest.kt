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

                assertEquals(OfflineMixRenderResult.Status.COMPLETED, result.status)
                assertEquals(8L, result.renderedFrames)
                assertEquals(listOf(0L, 2L, 4L, 6L), blocks.map { it.first })
                assertEquals(1_000.toShort(), blocks[0].second[0])
                assertEquals(1_000.toShort(), blocks[1].second[0])
                assertEquals(2_000.toShort(), blocks[1].second[2])
                assertEquals(2_000.toShort(), blocks[2].second[0])
                assertEquals(2_000.toShort(), blocks[3].second[0])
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
    fun rendersFirstTrackFromSavedCueInWhileOutputStartsAtZero() {
        val firstFile = File.createTempFile("resonate-render-cue-in-a-", ".pcm")
        val secondFile = File.createTempFile("resonate-render-cue-in-b-", ".pcm")
        try {
            OfflinePcmSpool(firstFile).use { spool ->
                spool.appendStereoPcm16(ShortArray(20) { index ->
                    (((index / 2) + 1) * 1_000).toShort()
                })
            }
            OfflinePcmSpool(secondFile).use {
                it.appendStereoPcm16(ShortArray(20) { 9_000 })
            }
            val first = openSpool(firstFile)
            val second = openSpool(secondFile)
            try {
                val blocks = mutableListOf<Pair<Long, ShortArray>>()
                val result = OfflineMixPcmRenderer(blockFrames = 1).render(
                    tracks = listOf(first, second),
                    transitions = listOf(
                        OfflineRenderTransition(
                            outputStartFrame = 3,
                            durationFrames = 2,
                            outgoingSourceStartFrame = 5,
                            incomingSourceStartFrame = 0,
                        ),
                    ),
                    totalFrames = 8,
                    initialSourceStartFrame = 2,
                    onPcmBlock = { start, samples -> blocks += start to samples.copyOf() },
                )

                assertEquals(OfflineMixRenderResult.Status.COMPLETED, result.status)
                assertEquals(8L, result.renderedFrames)
                assertEquals((0L..7L).toList(), blocks.map { it.first })
                assertEquals(3_000.toShort(), blocks[0].second[0])
                assertEquals(4_000.toShort(), blocks[1].second[0])
                assertEquals(5_000.toShort(), blocks[2].second[0])
                assertEquals(6_000.toShort(), blocks[3].second[0])
                assertEquals(9_000.toShort(), blocks[4].second[0])
                assertEquals(9_000.toShort(), blocks[5].second[0])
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
    fun rendersThreeTrackChainWithGapAndContinuousSourceCues() {
        val files = listOf(
            File.createTempFile("resonate-render-chain-a-", ".pcm"),
            File.createTempFile("resonate-render-chain-b-", ".pcm"),
            File.createTempFile("resonate-render-chain-c-", ".pcm"),
        )
        try {
            OfflinePcmSpool(files[0]).use { it.appendStereoPcm16(ShortArray(8) { 1_000 }) }
            OfflinePcmSpool(files[1]).use { it.appendStereoPcm16(ShortArray(12) { 2_000 }) }
            OfflinePcmSpool(files[2]).use { it.appendStereoPcm16(ShortArray(8) { 3_000 }) }
            val tracks = files.map(::openSpool)
            try {
                val blocks = mutableListOf<Pair<Long, ShortArray>>()
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = tracks,
                    transitions = listOf(
                        OfflineRenderTransition(
                            outputStartFrame = 2,
                            durationFrames = 2,
                            outgoingSourceStartFrame = 2,
                            incomingSourceStartFrame = 0,
                        ),
                        OfflineRenderTransition(
                            outputStartFrame = 6,
                            durationFrames = 2,
                            outgoingSourceStartFrame = 4,
                            incomingSourceStartFrame = 0,
                        ),
                    ),
                    totalFrames = 10,
                    onPcmBlock = { start, samples -> blocks += start to samples },
                )

                assertEquals(OfflineMixRenderResult.Status.COMPLETED, result.status)
                assertEquals(10L, result.renderedFrames)
                assertEquals(listOf(0L, 2L, 4L, 6L, 8L), blocks.map { it.first })
                assertEquals(1_000.toShort(), blocks[0].second[0])
                // First crossfade begins with the outgoing deck and ends on the incoming deck.
                assertEquals(1_000.toShort(), blocks[1].second[0])
                assertEquals(2_000.toShort(), blocks[1].second[2])
                // The gap is filled by the active middle track, continuing at source frame 2.
                assertEquals(2_000.toShort(), blocks[2].second[0])
                assertEquals(2_000.toShort(), blocks[2].second[2])
                // The second crossfade hands off to track C, followed by its final section.
                assertEquals(2_000.toShort(), blocks[3].second[0])
                assertEquals(3_000.toShort(), blocks[3].second[2])
                assertEquals(3_000.toShort(), blocks[4].second[0])
            } finally {
                tracks.forEach { it.close() }
            }
        } finally {
            files.forEach { it.delete() }
        }
    }

    @Test
    fun mixesSfxAcrossOutputBlockBoundariesAtItsExactCueFrame() {
        val file = File.createTempFile("resonate-sfx-overlay-", ".pcm")
        try {
            OfflinePcmSpool(file).use { it.appendStereoPcm16(ShortArray(16) { 1000 }) }
            val spool = openSpool(file)
            try {
                val blocks = mutableListOf<Pair<Long, ShortArray>>()
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(spool),
                    transitions = emptyList(),
                    totalFrames = 8,
                    sfxCues = listOf(OfflineRenderSfxCue(
                        outputStartFrame = 1,
                        stereoPcm16 = shortArrayOf(1000, 1000, 2000, 2000, 3000, 3000, 4000, 4000),
                        gain = 0.1,
                    )),
                    onPcmBlock = { start, samples -> blocks += start to samples.copyOf() },
                )
                assertEquals(OfflineMixRenderResult.Status.COMPLETED, result.status)
                assertEquals(1000.toShort(), blocks[0].second[0])
                assertEquals(1100.toShort(), blocks[0].second[2])
                assertEquals(1200.toShort(), blocks[1].second[0])
                assertEquals(1300.toShort(), blocks[1].second[2])
                assertEquals(1400.toShort(), blocks[2].second[0])
                assertEquals(1000.toShort(), blocks[2].second[2])
                assertEquals(1000.toShort(), blocks[3].second[0])
            } finally { spool.close() }
        } finally { file.delete() }
    }

    @Test
    fun appliesIncomingBassDuckOnlyToThePlannedCrossfadeWindow() {
        val files = listOf(
            File.createTempFile("resonate-bass-duck-out-", ".pcm"),
            File.createTempFile("resonate-bass-duck-in-", ".pcm"),
        )
        try {
            OfflinePcmSpool(files[0]).use { it.appendStereoPcm16(ShortArray(16) { 0 }) }
            OfflinePcmSpool(files[1]).use { it.appendStereoPcm16(ShortArray(16) { 10_000 }) }
            val tracks = files.map(::openSpool)
            try {
                val duckedBlocks = mutableListOf<Pair<Long, ShortArray>>()
                val ducked = OfflineMixPcmRenderer(blockFrames = 1).render(
                    tracks = tracks,
                    transitions = listOf(OfflineRenderTransition(
                        outputStartFrame = 0,
                        durationFrames = 4,
                        outgoingSourceStartFrame = 0,
                        incomingSourceStartFrame = 0,
                        bassDuckAmount = 0.35,
                        bassDuckDurationFrames = 2,
                    )),
                    totalFrames = 8,
                    sampleRate = 44_100,
                    onPcmBlock = { start, samples -> duckedBlocks += start to samples },
                )
                val baselineBlocks = mutableListOf<Pair<Long, ShortArray>>()
                val baseline = OfflineMixPcmRenderer(blockFrames = 1).render(
                    tracks = tracks,
                    transitions = listOf(OfflineRenderTransition(
                        outputStartFrame = 0,
                        durationFrames = 4,
                        outgoingSourceStartFrame = 0,
                        incomingSourceStartFrame = 0,
                    )),
                    totalFrames = 8,
                    onPcmBlock = { start, samples -> baselineBlocks += start to samples },
                )
                assertEquals(OfflineMixRenderResult.Status.COMPLETED, ducked.status)
                assertEquals(OfflineMixRenderResult.Status.COMPLETED, baseline.status)
                assert(duckedBlocks[1].second[0] < baselineBlocks[1].second[0])
                assertEquals(baselineBlocks[4].second[0], duckedBlocks[4].second[0])
            } finally {
                tracks.forEach { it.close() }
            }
        } finally {
            files.forEach { it.delete() }
        }
    }

    @Test
    fun rejectsDiscontinuousOutgoingCueBeforeEmittingThatTransition() {
        val firstFile = File.createTempFile("resonate-render-cue-a-", ".pcm")
        val secondFile = File.createTempFile("resonate-render-cue-b-", ".pcm")
        try {
            OfflinePcmSpool(firstFile).use { it.appendStereoPcm16(ShortArray(12) { 1_000 }) }
            OfflinePcmSpool(secondFile).use { it.appendStereoPcm16(ShortArray(12) { 2_000 }) }
            val first = openSpool(firstFile)
            val second = openSpool(secondFile)
            try {
                var emittedFrames = 0L
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(first, second),
                    transitions = listOf(
                        OfflineRenderTransition(
                            outputStartFrame = 4,
                            durationFrames = 2,
                            outgoingSourceStartFrame = 5,
                            incomingSourceStartFrame = 0,
                        ),
                    ),
                    totalFrames = 8,
                    onPcmBlock = { _, samples -> emittedFrames += samples.size / 2 },
                )
                assertEquals(OfflineMixRenderResult.Status.FAILED, result.status)
                assertEquals(0L, result.renderedFrames)
                assertEquals(0L, emittedFrames)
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
                assertEquals(OfflineMixRenderResult.Status.CANCELLED, result.status)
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
    fun callbackCancellationIsReportedAsCancellationNotRenderFailure() {
        val file = File.createTempFile("resonate-render-callback-cancel-", ".pcm")
        try {
            OfflinePcmSpool(file).use { it.appendStereoPcm16(ShortArray(20) { 500 }) }
            val spool = openSpool(file)
            try {
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(spool),
                    transitions = emptyList(),
                    totalFrames = 10,
                    onPcmBlock = { _, _ -> throw OfflineRenderCancelledException() },
                )
                assertEquals(OfflineMixRenderResult.Status.CANCELLED, result.status)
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
                assertEquals(OfflineMixRenderResult.Status.FAILED, result.status)
                assertEquals(0L, result.renderedFrames)
            } finally {
                spool.close()
            }
        } finally {
            file.delete()
        }
    }


    @Test
    fun usesOneConfiguredOfflineDspHandleAcrossAllSectionsAndTransitions() {
        val firstFile = File.createTempFile("resonate-render-dsp-a-", ".pcm")
        val secondFile = File.createTempFile("resonate-render-dsp-b-", ".pcm")
        val processedHandles = mutableListOf<Long>()
        val destroyedHandles = mutableListOf<Long>()
        val api = object : com.Aetherion.Resonate.dsp.OfflineDspSession.NativeApi {
            override fun ensureLoaded() = true
            override fun create(sampleRate: Double, channels: Int) = 77L
            override fun configure(
                handle: Long,
                config: com.Aetherion.Resonate.dsp.OfflineDspConfiguration,
            ) = true
            override fun process(
                handle: Long,
                buffer: java.nio.ByteBuffer,
                frames: Int,
                channels: Int,
                sampleRate: Double,
            ): Int {
                processedHandles += handle
                return 0
            }
            override fun destroy(handle: Long) { destroyedHandles += handle }
        }
        try {
            OfflinePcmSpool(firstFile).use { it.appendStereoPcm16(ShortArray(12) { 1000 }) }
            OfflinePcmSpool(secondFile).use { it.appendStereoPcm16(ShortArray(12) { 2000 }) }
            val first = openSpool(firstFile)
            val second = openSpool(secondFile)
            val dsp = com.Aetherion.Resonate.dsp.OfflineDspSession.create(44_100, 2, api)!!
            try {
                assertEquals(true, dsp.configure("{}"))
                val result = OfflineMixPcmRenderer(blockFrames = 2).render(
                    tracks = listOf(first, second),
                    transitions = listOf(OfflineRenderTransition(2, 2, 2, 0)),
                    totalFrames = 8,
                    dspSession = dsp,
                    onPcmBlock = { _, _ -> },
                )
                assertEquals(OfflineMixRenderResult.Status.COMPLETED, result.status)
                assertEquals(listOf(77L, 77L, 77L, 77L), processedHandles)
                assertTrue(destroyedHandles.isEmpty())
            } finally {
                dsp.close()
                first.close()
                second.close()
            }
            assertEquals(listOf(77L), destroyedHandles)
        } finally {
            firstFile.delete()
            secondFile.delete()
        }
    }

    private fun openSpool(file: File): OfflinePcmSpool =
        OfflinePcmSpool.openExisting(file)
}
