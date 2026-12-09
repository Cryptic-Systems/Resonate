package com.aetherion.resonate.dsp

import com.aetherion.resonate.dsp.DjScratchPcmRingBuffer
import com.aetherion.resonate.dsp.DjScratchControlMailbox
import com.Aetherion.Resonate.dsp.DjScratchRenderPolicy
import com.Aetherion.Resonate.dsp.DjScratchTrackWindowRenderPolicy
import androidx.media3.common.C
import com.Aetherion.Resonate.BuildConfig
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong

/**
 * First Resonate user processor (after Media3 PCM conversion/trimming/channel
 * mapping). It binds each PCM block to the PTS recorded by TimestampedDjAudioSink,
 * captures bounded per-deck PCM history, and applies scratch rendering only
 * while a valid deck control is active. Normal playback remains byte-for-byte
 * pass-through. Before a scratch cursor is established, an invalid anchor keeps
 * the original input; after scratch is active, a render failure performs a
 * short recovery crossfade back to Media3 decoder PCM instead of silencing the deck.
 */
internal class DjScratchTimestampProcessor(
    private val ledger: DjScratchTimestampLedger,
    private val controlMailbox: DjScratchControlMailbox = DjScratchControlMailbox(),
    private val deckId: String = "A",
    private val enableScratchRendering: Boolean =
        BuildConfig.ENABLE_DJ_SCRATCH_TESTING,
) : BaseAudioProcessor() {
    @Volatile
    private var lastConsumedTimestamp: DjScratchPcmTimestamp? = null
    // Source-media time represented by the PCM most recently emitted downstream.
    // During scratch this follows the platter cursor, not decoder-ahead input PTS.
    @Volatile
    private var lastOutputMediaTimeUs: Long? = null

    internal data class SourceTimestampObservation(
        val sequence: Long,
        val presentationTimeUs: Long,
    )

    // Published as one immutable value so the control thread cannot combine a
    // new sequence with an old PTS while the sink callback is advancing.
    @Volatile
    private var latestSourceObservation: SourceTimestampObservation? = null
    private var sourceTimestampSequence = 0L

    // Immutable control snapshot sampled once per input block on the audio thread.
    @Volatile
    private var latestControlSnapshot: DjScratchControlMailbox.Snapshot? = null
    private var lastMailboxGeneration = Long.MIN_VALUE

    internal fun latestControlSnapshotForTest(): DjScratchControlMailbox.Snapshot? =
        latestControlSnapshot

    internal data class PublishedHistoryWindow(
        val oldestMediaTimeUs: Long,
        val newestMediaTimeUs: Long,
        val availableFrames: Int,
        val monotonic: Boolean,
        val latestContiguousStartMediaTimeUs: Long,
        val latestContiguousAvailableFrames: Int,
    )

    // Read by the control thread without touching the audio-thread-owned ring.
    @Volatile
    private var publishedHistoryWindow: PublishedHistoryWindow? = null

    /** True only after timestamped PCM has warmed the ring around the audible anchor. */
    internal fun isLiveScratchReady(anchorMediaTimeUs: Long? = null): Boolean {
        if (!enableScratchRendering || !configured || ringCapacityFrames <= 0) return false
        val window = publishedHistoryWindow ?: return false
        val minimumWarmFrames = (configuredSampleRate / 20).coerceAtLeast(1)
        if (!window.monotonic ||
            window.latestContiguousAvailableFrames < minimumWarmFrames
        ) return false
        return anchorMediaTimeUs == null ||
            anchorMediaTimeUs in window.latestContiguousStartMediaTimeUs..window.newestMediaTimeUs
    }

    // One bounded PCM history and render cursor per physical deck.
    private var pcmRing: DjScratchPcmRingBuffer? = null
    @Volatile private var ringCapacityFrames = 0
    @Volatile private var configured = false
    @Volatile private var configuredSampleRate = 0
    @Volatile private var ringAvailableFrames = 0
    @Volatile private var cursorMediaTimeUs: Long? = null
    // Once an established scratch cursor loses valid PCM, stop attempting to
    // render that gesture until its generation is retired. Recover audio by
    // crossfading once to Media3's advancing decoder output; never latch silence.
    @Volatile private var scratchRenderFaulted = false
    @Volatile private var scratchFaultControlSequence: Long? = null
    private val lastRenderedSamples = ShortArray(2)
    private var hasLastRenderedSamples = false
    private val renderPolicy = DjScratchRenderPolicy()
    private val trackWindowRenderPolicy = DjScratchTrackWindowRenderPolicy()
    private val pcmBlocks = AtomicLong()
    private val timestampMatches = AtomicLong()
    private val timestampMisses = AtomicLong()
    private val activeControlBlocks = AtomicLong()
    private val renderedBlocks = AtomicLong()
    private val windowRenderedBlocks = AtomicLong()
    private val ringRenderedBlocks = AtomicLong()
    private val windowCacheMisses = AtomicLong()
    private val activeRenderFallbacks = AtomicLong()
    private val historyGenerationResets = AtomicLong()
    private val protectedAppendRejections = AtomicLong()

    internal fun diagnosticsSnapshot(): Map<String, Any?> {
        val control = latestControlSnapshot
        return mapOf(
            "processorPresent" to true,
            "configured" to configured,
            "scratchRenderingEnabled" to enableScratchRendering,
            "deckId" to deckId,
            "pcmBlocks" to pcmBlocks.get(),
            "timestampMatches" to timestampMatches.get(),
            "timestampMisses" to timestampMisses.get(),
            "activeControlBlocks" to activeControlBlocks.get(),
            "renderedBlocks" to renderedBlocks.get(),
            "windowRenderedBlocks" to windowRenderedBlocks.get(),
            "ringRenderedBlocks" to ringRenderedBlocks.get(),
            "windowCacheMisses" to windowCacheMisses.get(),
            "activeRenderFallbacks" to activeRenderFallbacks.get(),
            "historyGenerationResets" to historyGenerationResets.get(),
            "protectedAppendRejections" to protectedAppendRejections.get(),
            "ringCapacityFrames" to ringCapacityFrames,
            "ringAvailableFrames" to ringAvailableFrames,
            "historyOldestMediaTimeUs" to publishedHistoryWindow?.oldestMediaTimeUs,
            "historyNewestMediaTimeUs" to publishedHistoryWindow?.newestMediaTimeUs,
            "historyLatestContiguousStartMediaTimeUs" to
                publishedHistoryWindow?.latestContiguousStartMediaTimeUs,
            "historyMonotonic" to publishedHistoryWindow?.monotonic,
            "historyWarm" to isLiveScratchReady(),
            "cursorMediaTimeUs" to cursorMediaTimeUs,
            "scratchRenderFaulted" to scratchRenderFaulted,
            "scratchFaultControlSequence" to scratchFaultControlSequence,
            "scratchRecoveryMode" to if (scratchRenderFaulted) "decoder_passthrough" else "scratch_or_normal",
            "lastControlActive" to (control?.active == true),
            "lastControlVelocity" to control?.velocity,
            "lastControlAnchorMediaTimeUs" to control?.anchorMediaTimeUs,
            "mailboxGeneration" to lastMailboxGeneration,
        )
    }

    internal fun lastConsumedTimestampForTest(): DjScratchPcmTimestamp? =
        lastConsumedTimestamp

    /** Timestamp for post-DSP capture: cursor time for rendered scratch PCM, source PTS otherwise. */
    internal fun releaseTailTimestampUs(): Long? =
        lastOutputMediaTimeUs ?: lastConsumedTimestamp?.presentationTimeUs

    /** Latest source-media PTS observed at the post-DSP release boundary. */
    internal fun latestSourcePresentationTimeUs(): Long? =
        latestSourceObservation?.presentationTimeUs

    internal fun sourceTimestampObservation(): SourceTimestampObservation? =
        latestSourceObservation

    /** Current scratch cursor, if a rendered scratch block has established one. */
    internal fun scratchCursorMediaTimeUs(): Long? = cursorMediaTimeUs

    internal fun isScratchRenderFaulted(): Boolean = scratchRenderFaulted

    internal fun pcmRingForTest(): DjScratchPcmRingBuffer? = pcmRing

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        // Timestamp mapping is valid only for the PCM16 path used by the native
        // DSP processor. Other formats are passed through without metadata.
        lastConsumedTimestamp = null
        lastOutputMediaTimeUs = null
        latestSourceObservation = null
        configured = true
        configuredSampleRate = inputAudioFormat.sampleRate
        publishedHistoryWindow = null
        DspEngineSinkHook.trackScratchProcessor(this, deckId)
        pcmRing = if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT &&
            inputAudioFormat.sampleRate > 0 && inputAudioFormat.channelCount in 1..2
        ) {
            DjScratchPcmRingBuffer(
                sampleRate = inputAudioFormat.sampleRate,
                channelCount = inputAudioFormat.channelCount,
                capacityFrames = (inputAudioFormat.sampleRate * 4L)
                    .coerceAtMost(DjScratchPcmRingBuffer.MAX_CAPACITY_FRAMES.toLong())
                    .toInt(),
            )
        } else {
            null
        }
        ringCapacityFrames = pcmRing?.capacityFrames ?: 0
        ringAvailableFrames = 0
        publishedHistoryWindow = null
        lastMailboxGeneration = controlMailbox.state().generation
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        if (!inputBuffer.hasRemaining()) return
        pcmBlocks.incrementAndGet()

        // clear() advances the mailbox generation atomically with removing its
        // command. The audio thread observes that boundary and retires all
        // pre-seek/pre-transition PCM before accepting another frame.
        val mailboxState = controlMailbox.state()
        if (mailboxState.generation != lastMailboxGeneration) {
            pcmRing?.clear()
            ringAvailableFrames = 0
            publishedHistoryWindow = null
            renderPolicy.reset()
            trackWindowRenderPolicy.reset()
            latestControlSnapshot = null
            scratchRenderFaulted = false
            scratchFaultControlSequence = null
            hasLastRenderedSamples = false
            lastMailboxGeneration = mailboxState.generation
            historyGenerationResets.incrementAndGet()
        }
        latestControlSnapshot = mailboxState.snapshot
        if (latestControlSnapshot?.active == true) activeControlBlocks.incrementAndGet()

        val timestamp = ledger.consume(
            inputBuffer,
            inputAudioFormat.sampleRate,
            inputAudioFormat.channelCount,
        )
        lastConsumedTimestamp = timestamp
        if (timestamp != null) {
            sourceTimestampSequence += 1L
            latestSourceObservation = SourceTimestampObservation(
                sequence = sourceTimestampSequence,
                presentationTimeUs = timestamp.presentationTimeUs,
            )
            timestampMatches.incrementAndGet()
            val ring = pcmRing
            // Keep feeding fresh decoder PCM while protecting the active
            // render cursor from ring wrap. During reverse/hold, appending stops
            // only when it would evict a frame the platter still needs; during
            // forward/release playback it can continue to extend the live tail.
            val control = latestControlSnapshot
            val protectedFrame = when {
                renderPolicy.isScratchActiveForTest() ->
                    kotlin.math.floor(renderPolicy.cursorFrameForTest()).toLong()
                control?.active == true ->
                    ring?.framePositionAtMediaTimeUs(control.anchorMediaTimeUs)
                        ?.let { kotlin.math.floor(it).toLong() }
                else -> null
            }
            val appendedFrames = ring?.append(
                inputBuffer,
                timestamp.presentationTimeUs,
                protectedFrame = protectedFrame,
            ) ?: 0
            if (protectedFrame != null && appendedFrames == 0) {
                protectedAppendRejections.incrementAndGet()
            }
            if (ring != null) {
                val oldest = ring.oldestMediaTimeUs
                val newest = ring.newestMediaTimeUs
                val latestSegmentStart = ring.latestContiguousSegmentStartMediaTimeUs
                publishedHistoryWindow = if (
                    oldest != null && newest != null && latestSegmentStart != null
                ) {
                    PublishedHistoryWindow(
                        oldestMediaTimeUs = oldest,
                        newestMediaTimeUs = newest,
                        availableFrames = ring.availableFrames,
                        monotonic = ring.hasMonotonicMediaTimes,
                        latestContiguousStartMediaTimeUs = latestSegmentStart,
                        latestContiguousAvailableFrames =
                            ring.latestContiguousSegmentAvailableFrames,
                    )
                } else {
                    null
                }
            }
        } else {
            timestampMisses.incrementAndGet()
        }
        val output = replaceOutputBuffer(inputBuffer.remaining())
        if (scratchRenderFaulted && timestamp != null) {
            val control = latestControlSnapshot
            val windowSource = DspEngineSinkHook.scratchWindowSource(deckId)
            val anchorReady = control?.active == true &&
                (windowSource?.isReadyAt(control.anchorMediaTimeUs) == true ||
                    pcmRing?.framePositionAtMediaTimeUs(control.anchorMediaTimeUs) != null)
            // Re-arm only after valid timestamped PCM returns and a newer platter
            // sequence supplies a warm anchor. Never resume on a stale cursor.
            if (anchorReady && control?.sequence != scratchFaultControlSequence) {
                scratchRenderFaulted = false
                scratchFaultControlSequence = null
                renderPolicy.reset()
                trackWindowRenderPolicy.reset()
                hasLastRenderedSamples = false
            }
        }
        if (scratchRenderFaulted) {
            // The failed scratch generation is retired logically, but keep the
            // deck audible while the control plane processes pointer-up/abort.
            // The first failed block was already faded back to decoder PCM.
            activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = timestamp?.presentationTimeUs ?: lastOutputMediaTimeUs
            cursorMediaTimeUs = null
            output.clear()
            output.put(inputBuffer.duplicate())
            output.flip()
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val ring = pcmRing
        val windowSource = DspEngineSinkHook.scratchWindowSource(deckId)
        val windowWasActive = trackWindowRenderPolicy.isScratchActive()
        val windowBlockStartUs = trackWindowRenderPolicy.cursorMediaTimeUs()
        val windowRendered = enableScratchRendering && timestamp != null &&
            windowSource != null && latestControlSnapshot != null &&
            trackWindowRenderPolicy.render(
                inputBuffer, output, windowSource, inputAudioFormat.sampleRate,
                inputAudioFormat.channelCount, latestControlSnapshot,
            )
        if (windowRendered) {
            lastOutputMediaTimeUs = windowBlockStartUs
            cursorMediaTimeUs = trackWindowRenderPolicy.cursorMediaTimeUs()
            renderedBlocks.incrementAndGet()
            windowRenderedBlocks.incrementAndGet()
            captureLastRenderedSamples(output)
            inputBuffer.position(inputBuffer.limit())
            return
        }
        // A cache miss during an active gesture must not bypass the rolling
        // timestamped PCM history. The track-wide decoder may be warming the
        // next window; if the ring still covers this anchor, keep scratching
        // from that real PCM instead of abruptly reverting to decoder-ahead
        // audio. Pointer-up remains stricter: a release miss cannot claim a
        // continuous sealed-tail splice, so it recovers to Media3 below.
        if (windowWasActive && !windowRendered) windowCacheMisses.incrementAndGet()
        if (windowWasActive && latestControlSnapshot?.active != true) {
            // The large decoded window may end exactly where the release block
            // begins (or miss because a new window is still decoding). Before
            // abandoning scratch continuity, try the final platter anchor in
            // the rolling live PCM ring. This is intentionally release-only:
            // active platter motion still prefers the higher-coverage window.
            val releaseContinued = ring != null &&
                renderPolicy.renderReleaseFromAnchor(
                    inputBuffer, output, ring, latestControlSnapshot,
                )
            if (releaseContinued) {
                lastOutputMediaTimeUs = latestControlSnapshot?.anchorMediaTimeUs
                cursorMediaTimeUs = renderPolicy.cursorMediaTimeUs(ring!!)
                renderedBlocks.incrementAndGet()
                ringRenderedBlocks.incrementAndGet()
                activeRenderFallbacks.incrementAndGet()
                captureLastRenderedSamples(output)
                inputBuffer.position(inputBuffer.limit())
                return
            }
            scratchRenderFaulted = true
            scratchFaultControlSequence = latestControlSnapshot?.sequence
            activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = timestamp?.presentationTimeUs ?: windowBlockStartUs
            cursorMediaTimeUs = null
            writeRecoveryPassThrough(inputBuffer, output)
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val scratchBlockStartMediaTimeUs = if (ring != null) {
            if (latestControlSnapshot?.active == true) {
                renderPolicy.cursorMediaTimeUs(ring) ?: latestControlSnapshot?.anchorMediaTimeUs
            } else {
                renderPolicy.cursorMediaTimeUs(ring)
            }
        } else null
        val scratchWasActive = renderPolicy.isScratchActiveForTest()
        val rendered = enableScratchRendering && timestamp != null && ring != null &&
            renderPolicy.render(inputBuffer, output, ring, latestControlSnapshot)
        ringAvailableFrames = ring?.availableFrames ?: 0
        if (rendered) {
            lastOutputMediaTimeUs = scratchBlockStartMediaTimeUs
            cursorMediaTimeUs = ring?.let(renderPolicy::cursorMediaTimeUs)
            renderedBlocks.incrementAndGet()
            ringRenderedBlocks.incrementAndGet()
            captureLastRenderedSamples(output)
            inputBuffer.position(inputBuffer.limit())
        } else if (scratchWasActive) {
            // A stale scratch cursor must not keep the deck silent. Fade the
            // last valid scratch sample into the advancing Media3 decoder block,
            // then remain on ordinary playback until this gesture is retired.
            scratchRenderFaulted = true
            scratchFaultControlSequence = latestControlSnapshot?.sequence
            activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = timestamp?.presentationTimeUs ?: scratchBlockStartMediaTimeUs
            cursorMediaTimeUs = null
            writeRecoveryPassThrough(inputBuffer, output)
            inputBuffer.position(inputBuffer.limit())
        } else {
            if (latestControlSnapshot?.active == true) activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = timestamp?.presentationTimeUs
            cursorMediaTimeUs = null
            // Before scratch has established a cursor, normal Media3 playback
            // remains the safe fallback for a missing/invalid initial anchor.
            output.clear()
            output.put(inputBuffer)
            output.flip()
        }
    }


    /** Save the final rendered PCM16 frame without allocating on the audio thread. */
    private fun captureLastRenderedSamples(output: ByteBuffer) {
        val channels = inputAudioFormat.channelCount
        if (channels !in 1..2 || output.limit() < channels * Short.SIZE_BYTES) {
            hasLastRenderedSamples = false
            return
        }
        val view = output.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(view.limit() - channels * Short.SIZE_BYTES)
        for (channel in 0 until channels) {
            lastRenderedSamples[channel] = view.short
        }
        hasLastRenderedSamples = true
    }

    /** Recover once into decoder PCM with a bounded 5ms crossfade. */
    private fun writeRecoveryPassThrough(input: ByteBuffer, output: ByteBuffer) {
        output.clear()
        val source = input.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val channels = inputAudioFormat.channelCount
        val bytesPerFrame = channels * Short.SIZE_BYTES
        if (channels !in 1..2 || bytesPerFrame <= 0 ||
            source.remaining() % bytesPerFrame != 0 || !hasLastRenderedSamples
        ) {
            output.put(source)
            output.flip()
            hasLastRenderedSamples = false
            return
        }
        val frames = source.remaining() / bytesPerFrame
        val fadeFrames = (inputAudioFormat.sampleRate / 200).coerceAtLeast(1).coerceAtMost(frames)
        for (frame in 0 until frames) {
            val blend = if (frame < fadeFrames) {
                (frame + 1).toFloat() / fadeFrames.toFloat()
            } else {
                1f
            }
            for (channel in 0 until channels) {
                val decoderSample = source.short.toInt()
                val recovered = if (frame < fadeFrames) {
                    (lastRenderedSamples[channel] +
                        (decoderSample - lastRenderedSamples[channel]) * blend).toInt()
                } else {
                    decoderSample
                }
                output.putShort(recovered.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort())
            }
        }
        output.flip()
        hasLastRenderedSamples = false
    }

    override fun onFlush() {
        lastConsumedTimestamp = null
        lastOutputMediaTimeUs = null
        latestSourceObservation = null
        // A release flush follows the service's muted, cursor-derived seek.
        // Resume pass-through only after platter control has been released;
        // an unrelated flush during active scratching must remain fail-closed.
        if (controlMailbox.snapshot()?.active != true) {
            scratchRenderFaulted = false
            scratchFaultControlSequence = null
            hasLastRenderedSamples = false
        }
        latestControlSnapshot = null
        pcmRing?.clear()
        ringAvailableFrames = 0
        publishedHistoryWindow = null
        cursorMediaTimeUs = null
        lastMailboxGeneration = controlMailbox.state().generation
        renderPolicy.reset()
        trackWindowRenderPolicy.reset()
    }

    override fun onReset() {
        DspEngineSinkHook.forgetScratchProcessor(this)
        lastConsumedTimestamp = null
        lastOutputMediaTimeUs = null
        latestSourceObservation = null
        latestControlSnapshot = null
        pcmRing?.clear()
        pcmRing = null
        ringCapacityFrames = 0
        configuredSampleRate = 0
        ringAvailableFrames = 0
        publishedHistoryWindow = null
        cursorMediaTimeUs = null
        scratchRenderFaulted = false
        scratchFaultControlSequence = null
        hasLastRenderedSamples = false
        configured = false
        lastMailboxGeneration = controlMailbox.state().generation
        renderPolicy.reset()
        trackWindowRenderPolicy.reset()
        ledger.clear()
    }
}
