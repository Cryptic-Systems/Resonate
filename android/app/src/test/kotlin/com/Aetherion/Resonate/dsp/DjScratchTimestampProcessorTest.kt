package com.aetherion.resonate.dsp

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchTimestampProcessorTest {
    private fun stereoPcm(): ByteBuffer =
        ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(100)
            putShort(101)
            putShort(200)
            putShort(201)
            flip()
        }

    private fun samples(buffer: ByteBuffer): List<Int> {
        val copy = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val result = ArrayList<Int>()
        while (copy.remaining() >= Short.SIZE_BYTES) result += copy.short.toInt()
        return result
    }

    private fun bytes(buffer: ByteBuffer): ByteArray {
        val copy = buffer.duplicate()
        return ByteArray(copy.remaining()).also(copy::get)
    }

    @Test
    fun capturesTimestampedPcmBeforeDspAndPassesOriginalAudioThrough() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 48_000, channelCount = 2, encoderDelayFrames = 0)
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush() // Activate the configured format before queueInput.
        val input = stereoPcm()
        val original = bytes(input)
        ledger.record(input, 1_000_000L)

        processor.queueInput(input)

        assertTrue(bytes(processor.output).contentEquals(original))
        assertEquals(input.limit(), input.position())
        assertEquals(1_000_000L, processor.lastConsumedTimestampForTest()?.presentationTimeUs)
        val ring = processor.pcmRingForTest()!!
        assertEquals(2, ring.availableFrames)
        assertEquals(1_000_020L, ring.mediaTimeUsAtFrame(1L))
        val frame = ShortArray(2)
        assertTrue(ring.readFrame(1L, frame))
        assertEquals(200, frame[0].toInt())
        assertEquals(201, frame[1].toInt())
    }

    @Test
    fun liveScratchReadinessRequiresWarmTimestampedHistoryContainingAudibleAnchor() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 1_000, channelCount = 2, encoderDelayFrames = 0)
        val enabled = DjScratchTimestampProcessor(
            ledger,
            enableScratchRendering = true,
        )
        enabled.configure(AudioProcessor.AudioFormat(1_000, 2, C.ENCODING_PCM_16BIT))
        enabled.flush()
        assertEquals(false, enabled.isLiveScratchReady())

        val history = ByteBuffer.allocateDirect(100 * 2 * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN).apply {
                repeat(100) { frame ->
                    putShort((frame + 1).toShort())
                    putShort((frame + 2).toShort())
                }
                flip()
            }
        ledger.record(history, 1_000_000L)
        enabled.queueInput(history)

        assertEquals(true, enabled.isLiveScratchReady())
        assertEquals(true, enabled.isLiveScratchReady(1_050_000L))
        assertEquals(false, enabled.isLiveScratchReady(900_000L))
        assertEquals(false, enabled.isLiveScratchReady(1_200_000L))

        // A protected append stall can leave a forward timestamp hole while
        // preserving globally monotonic timestamps. Readiness must not accept
        // an anchor inside that hole or in an older retained segment.
        val postGap = ByteBuffer.allocateDirect(100 * 2 * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN).apply {
                repeat(100) { frame ->
                    putShort((300 + frame).toShort())
                    putShort((400 + frame).toShort())
                }
                flip()
            }
        ledger.record(postGap, 2_000_000L)
        enabled.queueInput(postGap)
        assertEquals(false, enabled.isLiveScratchReady(1_050_000L))
        assertEquals(false, enabled.isLiveScratchReady(1_500_000L))
        assertEquals(true, enabled.isLiveScratchReady(2_000_000L))
        assertEquals(true, enabled.isLiveScratchReady(2_001_000L))

        val disabled = DjScratchTimestampProcessor(
            DjScratchTimestampLedger(),
            enableScratchRendering = false,
        )
        disabled.configure(AudioProcessor.AudioFormat(1_000, 2, C.ENCODING_PCM_16BIT))
        disabled.flush()
        assertEquals(false, disabled.isLiveScratchReady())

        val unsupported = DjScratchTimestampProcessor(
            DjScratchTimestampLedger(),
            enableScratchRendering = true,
        )
        unsupported.configure(AudioProcessor.AudioFormat(48_000, 6, C.ENCODING_PCM_16BIT))
        unsupported.flush()
        assertEquals(false, unsupported.isLiveScratchReady())
    }

    @Test
    fun untimestampedBlocksRemainPassThroughAndAreNotAddedToHistory() {
        val ledger = DjScratchTimestampLedger()
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush()
        val input = stereoPcm()
        val original = bytes(input)

        processor.queueInput(input)

        assertTrue(bytes(processor.output).contentEquals(original))
        assertEquals(0, processor.pcmRingForTest()!!.availableFrames)
        assertNull(processor.lastConsumedTimestampForTest())
    }

    @Test
    fun flushInvalidatesCapturedHistoryAndResetReleasesIt() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 48_000, channelCount = 2, encoderDelayFrames = 0)
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush()
        val input = stereoPcm()
        ledger.record(input, 1_000L)
        processor.queueInput(input)
        val ring = processor.pcmRingForTest()!!
        assertEquals(2, ring.availableFrames)

        processor.flush()

        assertEquals(0, ring.availableFrames)
        assertNull(processor.lastConsumedTimestampForTest())

        processor.reset()
        assertNull(processor.pcmRingForTest())
    }

    @Test
    fun activeMailboxRemainsPassThroughWhenRenderingIsExplicitlyDisabled() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
        val mailbox = DjScratchControlMailbox()
        val processor = DjScratchTimestampProcessor(ledger, mailbox, enableScratchRendering = false)
        processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()

        val history = ByteBuffer.allocateDirect(10).order(ByteOrder.LITTLE_ENDIAN).apply {
            listOf(0, 1_000, 2_000, 3_000, 4_000).forEach { putShort(it.toShort()) }
            flip()
        }
        val historyOriginal = bytes(history)
        ledger.record(history, 10_000L)
        processor.queueInput(history)
        assertTrue(bytes(processor.output).contentEquals(historyOriginal))

        val activeInput = ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN).apply {
            listOf(5_000, 6_000, 7_000, 8_000).forEach { putShort(it.toShort()) }
            flip()
        }
        val original = bytes(activeInput)
        ledger.record(activeInput, 15_000L)
        assertTrue(mailbox.publish("track-1", true, -1.0, 17_000L))
        processor.queueInput(activeInput)

        assertTrue(bytes(processor.output).contentEquals(original))
        assertEquals(activeInput.limit(), activeInput.position())
        assertEquals(9, processor.pcmRingForTest()!!.availableFrames)
        val diagnostics = processor.diagnosticsSnapshot()
        assertEquals(2L, diagnostics["timestampMatches"])
        assertEquals(0L, diagnostics["timestampMisses"])
        assertEquals(1L, diagnostics["activeControlBlocks"])
        assertEquals(0L, diagnostics["renderedBlocks"])
        assertEquals(1L, diagnostics["activeRenderFallbacks"])
    }


    @Test
    fun postDspCaptureTimestampFollowsScratchCursorInsteadOfDecoderAheadPts() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
        val mailbox = DjScratchControlMailbox()
        val processor = DjScratchTimestampProcessor(
            ledger = ledger,
            controlMailbox = mailbox,
            enableScratchRendering = true,
        )
        processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()

        val history = ByteBuffer.allocateDirect(10).order(ByteOrder.LITTLE_ENDIAN).apply {
            listOf(100, 200, 300, 400, 500).forEach { putShort(it.toShort()) }
            flip()
        }
        ledger.record(history, 10_000L)
        processor.queueInput(history)

        val active = ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN).apply {
            listOf(600, 700, 800, 900).forEach { putShort(it.toShort()) }
            flip()
        }
        ledger.record(active, 15_000L)
        assertTrue(mailbox.publish("track-1", true, 1.0, 12_000L))
        processor.queueInput(active)

        assertEquals(15_000L, processor.lastConsumedTimestampForTest()?.presentationTimeUs)
        assertEquals(12_000L, processor.releaseTailTimestampUs())
        assertEquals(16_000L, processor.diagnosticsSnapshot()["cursorMediaTimeUs"])
    }


    @Test
    fun activeTrackWindowCacheMissFallsBackToRetainedRollingPcm() {
        val worker = java.util.concurrent.Executor { task -> task.run() }
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            windowDurationUs = 1_000_000L,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                if (center > 1_000_000L) return@Decoder null
                DjScratchTrackPcmWindowSource.Window(
                    trackKey = key,
                    startMediaTimeUs = 0L,
                    sampleRate = 8_000,
                    channelCount = 1,
                    samples = ShortArray(8_000) { 7_000 },
                )
            },
        )
        source.setTrack("deck-A|track-1")
        source.request(500_000L)
        DspEngineSinkHook.setScratchWindowSource("A", source)
        try {
            val ledger = DjScratchTimestampLedger()
            ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
            val mailbox = DjScratchControlMailbox()
            val processor = DjScratchTimestampProcessor(
                ledger = ledger,
                controlMailbox = mailbox,
                deckId = "A",
                enableScratchRendering = true,
            )
            processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
            processor.flush()

            val initialHistory = ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN).apply {
                listOf(100, 200, 300, 400).forEach { putShort(it.toShort()) }
                flip()
            }
            ledger.record(initialHistory, 500_000L)
            processor.queueInput(initialHistory)

            val firstScratchBlock = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(9_000)
                putShort(9_100)
                flip()
            }
            ledger.record(firstScratchBlock, 504_000L)
            assertTrue(mailbox.publish("track-1", true, 1.0, 500_000L))
            processor.queueInput(firstScratchBlock)
            assertEquals(listOf(7_000, 7_000), samples(processor.output))
            assertEquals(1L, processor.diagnosticsSnapshot()["windowRenderedBlocks"])

            // Keep a recent PCM anchor in the rolling ring that is outside the
            // first decoded window. The next track-window lookup will miss.
            val retainedAnchor = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(1_111)
                putShort(2_222)
                flip()
            }
            ledger.record(retainedAnchor, 1_490_000L)
            processor.queueInput(retainedAnchor)

            val decoderAhead = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(9_000)
                putShort(10_000)
                flip()
            }
            ledger.record(decoderAhead, 1_492_000L)
            assertTrue(mailbox.publish("track-1", true, 1.0, 1_490_000L))
            processor.queueInput(decoderAhead)

            assertEquals(listOf(1_111, 2_222), samples(processor.output))
            assertEquals(1L, processor.diagnosticsSnapshot()["windowCacheMisses"])
            assertEquals(1L, processor.diagnosticsSnapshot()["ringRenderedBlocks"])
        } finally {
            DspEngineSinkHook.setScratchWindowSource("A", null)
            source.close()
        }
    }

    @Test
    fun trackWindowReleaseMissContinuesFromFinalAnchorInRollingPcm() {
        val worker = java.util.concurrent.Executor { task -> task.run() }
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            windowDurationUs = 1_000_000L,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                if (center > 1_000_000L) return@Decoder null
                DjScratchTrackPcmWindowSource.Window(
                    trackKey = key,
                    startMediaTimeUs = 0L,
                    sampleRate = 8_000,
                    channelCount = 1,
                    samples = ShortArray(8_000) { 7_000 },
                )
            },
        )
        source.setTrack("deck-A|track-1")
        source.request(500_000L)
        DspEngineSinkHook.setScratchWindowSource("A", source)
        try {
            val ledger = DjScratchTimestampLedger()
            ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
            val mailbox = DjScratchControlMailbox()
            val processor = DjScratchTimestampProcessor(
                ledger = ledger,
                controlMailbox = mailbox,
                deckId = "A",
                enableScratchRendering = true,
            )
            processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
            processor.flush()

            val history = ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(100).putShort(200).putShort(300).putShort(400).flip()
            }
            ledger.record(history, 500_000L)
            processor.queueInput(history)

            val active = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(900).putShort(901).flip()
            }
            ledger.record(active, 504_000L)
            assertTrue(mailbox.publish("track-1", true, 1.0, 500_000L))
            processor.queueInput(active)
            assertEquals(listOf(7_000, 7_000), samples(processor.output))

            // The platter is released outside the current decoded window, but
            // its final anchor is still in the four-second rolling PCM history.
            val retained = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(1_111).putShort(2_222).flip()
            }
            ledger.record(retained, 1_490_000L)
            processor.queueInput(retained)

            val release = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
                putShort(9_000).putShort(10_000).flip()
            }
            ledger.record(release, 1_492_000L)
            assertTrue(mailbox.publish("track-1", false, 1.0, 1_490_000L))
            processor.queueInput(release)

            assertEquals(listOf(1_111, 2_222), samples(processor.output))
            assertEquals(1_490_000L, processor.releaseTailTimestampUs())
            assertEquals(1_492_000L, processor.diagnosticsSnapshot()["cursorMediaTimeUs"])
            assertEquals("scratch_or_normal", processor.diagnosticsSnapshot()["scratchRecoveryMode"])
        } finally {
            DspEngineSinkHook.setScratchWindowSource("A", null)
            source.close()
        }
    }

    @Test
    fun releaseKeepsRenderingCursorPcmInsteadOfDecoderAheadInput() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
        val mailbox = DjScratchControlMailbox()
        val processor = DjScratchTimestampProcessor(
            ledger = ledger,
            controlMailbox = mailbox,
            enableScratchRendering = true,
        )
        processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()

        val history = ByteBuffer.allocateDirect(20).order(ByteOrder.LITTLE_ENDIAN).apply {
            for (sample in 0 until 10) putShort((sample * 1_000).toShort())
            flip()
        }
        ledger.record(history, 0L)
        processor.queueInput(history)

        val active = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(10_000)
            putShort(11_000)
            flip()
        }
        ledger.record(active, 10_000L)
        assertTrue(mailbox.publish("track-1", true, 1.0, 5_000L))
        processor.queueInput(active)
        assertEquals(listOf(5_000, 6_000), samples(processor.output))
        // Decoder-ahead PCM may extend the tail while the active cursor remains
        // protected from ring wrap.
        assertEquals(12, processor.pcmRingForTest()!!.availableFrames)
        assertEquals(12L, processor.pcmRingForTest()!!.nextWriteFrame)

        val decoderAhead = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(20_000)
            putShort(21_000)
            flip()
        }
        ledger.record(decoderAhead, 12_000L)
        assertTrue(mailbox.publish("track-1", false, 1.0, 12_000L))
        processor.queueInput(decoderAhead)

        assertEquals(listOf(7_000, 8_000), samples(processor.output))
        assertEquals(14, processor.pcmRingForTest()!!.availableFrames)
        assertEquals(14L, processor.pcmRingForTest()!!.nextWriteFrame)
        assertEquals(7_000L, processor.releaseTailTimestampUs())
        assertEquals(9_000L, processor.diagnosticsSnapshot()["cursorMediaTimeUs"])
        assertEquals(2L, processor.diagnosticsSnapshot()["renderedBlocks"])

        // Simulate the retained history becoming unavailable before the
        // release coordinator has completed. Decoder-ahead PCM must not leak.
        processor.pcmRingForTest()!!.clear()
        val afterHistoryLoss = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(30_000)
            putShort(31_000)
            flip()
        }
        ledger.record(afterHistoryLoss, 14_000L)
        processor.queueInput(afterHistoryLoss)
        assertEquals(listOf(19_000, 31_000), samples(processor.output))
        assertEquals(1L, processor.diagnosticsSnapshot()["activeRenderFallbacks"])
        assertEquals("decoder_passthrough", processor.diagnosticsSnapshot()["scratchRecoveryMode"])
    }

    @Test
    fun scratchRenderFaultCrossfadesToDecoderAndRemainsAudibleUntilGenerationReset() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 1_000, channelCount = 1, encoderDelayFrames = 0)
        val mailbox = DjScratchControlMailbox()
        val processor = DjScratchTimestampProcessor(
            ledger = ledger,
            controlMailbox = mailbox,
            enableScratchRendering = true,
        )
        processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()

        val history = ByteBuffer.allocateDirect(10).order(ByteOrder.LITTLE_ENDIAN).apply {
            listOf(0, 1_000, 2_000, 3_000, 4_000).forEach { putShort(it.toShort()) }
            flip()
        }
        ledger.record(history, 10_000L)
        processor.queueInput(history)

        val active = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(5_000)
            putShort(6_000)
            flip()
        }
        ledger.record(active, 15_000L)
        assertTrue(mailbox.publish("track-1", true, 1.0, 12_000L))
        processor.queueInput(active)
        assertEquals(listOf(2_000, 3_000), samples(processor.output))

        // Lose the retained history after scratch has already become audible.
        processor.pcmRingForTest()!!.clear()
        val failed = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(20_000)
            putShort(21_000)
            flip()
        }
        ledger.record(failed, 17_000L)
        processor.queueInput(failed)
        assertEquals(listOf(11_500, 21_000), samples(processor.output))
        assertEquals(true, processor.diagnosticsSnapshot()["scratchRenderFaulted"])

        // Once recovered, subsequent blocks stay audible on the decoder path.
        assertTrue(mailbox.publish("track-1", false, 1.0, 17_000L))
        val releasing = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(22_000)
            putShort(23_000)
            flip()
        }
        ledger.record(releasing, 19_000L)
        processor.queueInput(releasing)
        assertEquals(listOf(22_000, 23_000), samples(processor.output))

        // The release coordinator's cursor-derived seek flushes Media3 at the
        // aligned boundary. With the platter released, a flush retires the
        // degraded scratch generation and restores normal scratch eligibility.
        processor.flush()
        val recovered = ByteBuffer.allocateDirect(2).order(ByteOrder.LITTLE_ENDIAN).apply {
            putShort(24_000)
            flip()
        }
        ledger.record(recovered, 21_000L)
        processor.queueInput(recovered)
        assertEquals(listOf(24_000), samples(processor.output))
        assertEquals(false, processor.diagnosticsSnapshot()["scratchRenderFaulted"])
    }

    @Test
    fun allocatesFourSecondsOfScratchHistoryPerDeck() {
        val processor = DjScratchTimestampProcessor(DjScratchTimestampLedger())
        processor.configure(AudioProcessor.AudioFormat(1_000, 1, C.ENCODING_PCM_16BIT))
        processor.flush()

        assertEquals(4_000, processor.pcmRingForTest()?.capacityFrames)
    }

    @Test
    fun media3FactoryInstallsTimestampScratchBeforeNativeDspAndReleaseCaptureAfterDsp() {
        val chain = DspEngineSinkHook.createProcessors(
            "A",
            DjScratchTimestampLedger(),
            DjScratchControlMailbox(),
        )
        try {
            assertEquals(4, chain.size)
            assertTrue(chain[0] is DjScratchTimestampProcessor)
            assertTrue(chain[1] is DspEngineAudioProcessor)
            assertTrue(chain[2] is DjRealtimeFxAudioProcessor)
            assertTrue(chain[3] is DjScratchReleaseTailCaptureProcessor)
            val diagnostics = DspEngineSinkHook.scratchDiagnostics("A")
            assertEquals(true, diagnostics["processorPresent"])
            assertEquals(false, diagnostics["configured"])
        } finally {
            DspEngineSinkHook.forgetDeck("A")
        }
    }

    @Test
    fun sourceTimestampObservationPublishesMonotonicSequenceAndExactPts() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 48_000, channelCount = 2, encoderDelayFrames = 0)
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush()

        val first = stereoPcm()
        ledger.record(first, 1_000_000L)
        processor.queueInput(first)
        val firstObservation = processor.sourceTimestampObservation()!!

        val second = stereoPcm()
        ledger.record(second, 1_000_042L)
        processor.queueInput(second)
        val secondObservation = processor.sourceTimestampObservation()!!

        assertEquals(1L, firstObservation.sequence)
        assertEquals(1_000_000L, firstObservation.presentationTimeUs)
        assertEquals(2L, secondObservation.sequence)
        assertEquals(1_000_042L, secondObservation.presentationTimeUs)
    }

    @Test
    fun flushClearsObservationButDoesNotReuseSequenceAcrossSeekBoundary() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 48_000, channelCount = 2, encoderDelayFrames = 0)
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush()

        val beforeSeek = stereoPcm()
        ledger.record(beforeSeek, 3_000_000L)
        processor.queueInput(beforeSeek)
        assertEquals(1L, processor.sourceTimestampObservation()?.sequence)

        processor.flush()
        assertNull(processor.sourceTimestampObservation())

        val afterSeek = stereoPcm()
        ledger.record(afterSeek, 2_000_000L)
        processor.queueInput(afterSeek)
        val observation = processor.sourceTimestampObservation()!!

        assertEquals(2L, observation.sequence)
        assertEquals(2_000_000L, observation.presentationTimeUs)
    }

    @Test
    fun untimestampedBlockCannotMasqueradeAsFreshPostSeekObservation() {
        val ledger = DjScratchTimestampLedger()
        ledger.configure(sampleRate = 48_000, channelCount = 2, encoderDelayFrames = 0)
        val processor = DjScratchTimestampProcessor(ledger)
        processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT))
        processor.flush()

        val timestamped = stereoPcm()
        ledger.record(timestamped, 4_000_000L)
        processor.queueInput(timestamped)
        val baseline = processor.sourceTimestampObservation()!!

        val untimestamped = stereoPcm()
        processor.queueInput(untimestamped)

        val latest = processor.sourceTimestampObservation()!!
        assertEquals(baseline.sequence, latest.sequence)
        assertEquals(baseline.presentationTimeUs, latest.presentationTimeUs)
        assertEquals(1L, processor.diagnosticsSnapshot()["timestampMisses"])
    }

    @Test
    fun unsupportedPcmLayoutDoesNotAllocateScratchHistory() {
        val processor = DjScratchTimestampProcessor(DjScratchTimestampLedger())
        processor.configure(AudioProcessor.AudioFormat(48_000, 6, C.ENCODING_PCM_16BIT))
        processor.flush()

        assertNull(processor.pcmRingForTest())
    }
}
