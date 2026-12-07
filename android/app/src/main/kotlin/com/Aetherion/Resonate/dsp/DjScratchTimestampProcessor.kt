package com.aetherion.resonate.dsp

import com.aetherion.resonate.dsp.DjScratchPcmRingBuffer
import com.aetherion.resonate.dsp.DjScratchControlMailbox
import com.Aetherion.Resonate.dsp.DjScratchRenderPolicy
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
 * the original input; after scratch is active, a render failure outputs silence
 * rather than leaking decoder-ahead PCM into the audible scratch timeline.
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
    )

    // Read by the control thread without touching the audio-thread-owned ring.
    @Volatile
    private var publishedHistoryWindow: PublishedHistoryWindow? = null

    /** True only after timestamped PCM has warmed the ring around the audible anchor. */
    internal fun isLiveScratchReady(anchorMediaTimeUs: Long? = null): Boolean {
        if (!enableScratchRendering || !configured || ringCapacityFrames <= 0) return false
        val window = publishedHistoryWindow ?: return false
        val minimumWarmFrames = (configuredSampleRate / 20).coerceAtLeast(1)
        if (!window.monotonic || window.availableFrames < minimumWarmFrames) return false
        return anchorMediaTimeUs == null ||
            anchorMediaTimeUs in window.oldestMediaTimeUs..window.newestMediaTimeUs
    }

    // One bounded PCM history and render cursor per physical deck.
    private var pcmRing: DjScratchPcmRingBuffer? = null
    @Volatile private var ringCapacityFrames = 0
    @Volatile private var configured = false
    @Volatile private var configuredSampleRate = 0
    @Volatile private var ringAvailableFrames = 0
    @Volatile private var cursorMediaTimeUs: Long? = null
    // Once an established scratch cursor loses valid PCM, keep output silent
    // until the control mailbox generation is explicitly retired. A one-block
    // fallback is insufficient: the next decoder block may still be ahead.
    @Volatile private var scratchRenderFaulted = false
    private val renderPolicy = DjScratchRenderPolicy()
    private val pcmBlocks = AtomicLong()
    private val timestampMatches = AtomicLong()
    private val timestampMisses = AtomicLong()
    private val activeControlBlocks = AtomicLong()
    private val renderedBlocks = AtomicLong()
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
            "activeRenderFallbacks" to activeRenderFallbacks.get(),
            "historyGenerationResets" to historyGenerationResets.get(),
            "protectedAppendRejections" to protectedAppendRejections.get(),
            "ringCapacityFrames" to ringCapacityFrames,
            "ringAvailableFrames" to ringAvailableFrames,
            "historyOldestMediaTimeUs" to publishedHistoryWindow?.oldestMediaTimeUs,
            "historyNewestMediaTimeUs" to publishedHistoryWindow?.newestMediaTimeUs,
            "historyMonotonic" to publishedHistoryWindow?.monotonic,
            "historyWarm" to isLiveScratchReady(),
            "cursorMediaTimeUs" to cursorMediaTimeUs,
            "scratchRenderFaulted" to scratchRenderFaulted,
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
            latestControlSnapshot = null
            scratchRenderFaulted = false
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
                publishedHistoryWindow = if (oldest != null && newest != null) {
                    PublishedHistoryWindow(
                        oldestMediaTimeUs = oldest,
                        newestMediaTimeUs = newest,
                        availableFrames = ring.availableFrames,
                        monotonic = ring.hasMonotonicMediaTimes,
                    )
                } else {
                    null
                }
            }
        } else {
            timestampMisses.incrementAndGet()
        }
        val output = replaceOutputBuffer(inputBuffer.remaining())
        if (scratchRenderFaulted) {
            // Keep silencing every subsequent block after a previously
            // established cursor fails. Only an explicit mailbox generation
            // reset may return this deck to ordinary pass-through playback.
            activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = cursorMediaTimeUs ?: lastOutputMediaTimeUs
            cursorMediaTimeUs = lastOutputMediaTimeUs
            output.clear()
            repeat(inputBuffer.remaining()) { output.put(0) }
            output.flip()
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val ring = pcmRing
        val scratchBlockStartMediaTimeUs = if (ring != null) {
            if (latestControlSnapshot?.active == true) {
                renderPolicy.cursorMediaTimeUs(ring) ?: latestControlSnapshot?.anchorMediaTimeUs
            } else {
                renderPolicy.cursorMediaTimeUs(ring)
            }
        } else {
            null
        }
        val scratchWasActive = renderPolicy.isScratchActiveForTest()
        val rendered = enableScratchRendering && timestamp != null && ring != null &&
            renderPolicy.render(inputBuffer, output, ring, latestControlSnapshot)
        ringAvailableFrames = ring?.availableFrames ?: 0
        if (rendered) {
            lastOutputMediaTimeUs = scratchBlockStartMediaTimeUs
            cursorMediaTimeUs = ring?.let(renderPolicy::cursorMediaTimeUs)
            renderedBlocks.incrementAndGet()
            // AudioProcessor.queueInput must consume its input even when the
            // renderer reads from a duplicate for zero-copy-safe history access.
            inputBuffer.position(inputBuffer.limit())
        } else if (scratchWasActive) {
            // Never leak decoder-ahead PCM after an established scratch timeline
            // loses its history/anchor. Latch the fault until mailbox generation
            // retirement so subsequent blocks cannot fall back to decoder PCM.
            scratchRenderFaulted = true
            activeRenderFallbacks.incrementAndGet()
            lastOutputMediaTimeUs = scratchBlockStartMediaTimeUs
            cursorMediaTimeUs = scratchBlockStartMediaTimeUs
            output.clear()
            repeat(inputBuffer.remaining()) { output.put(0) }
            output.flip()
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

    override fun onFlush() {
        lastConsumedTimestamp = null
        lastOutputMediaTimeUs = null
        latestSourceObservation = null
        // A release flush follows the service's muted, cursor-derived seek.
        // Resume pass-through only after platter control has been released;
        // an unrelated flush during active scratching must remain fail-closed.
        if (controlMailbox.snapshot()?.active != true) scratchRenderFaulted = false
        latestControlSnapshot = null
        pcmRing?.clear()
        ringAvailableFrames = 0
        publishedHistoryWindow = null
        cursorMediaTimeUs = null
        lastMailboxGeneration = controlMailbox.state().generation
        renderPolicy.reset()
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
        configured = false
        lastMailboxGeneration = controlMailbox.state().generation
        renderPolicy.reset()
        ledger.clear()
    }
}
