package com.aetherion.resonate.dsp

import android.media.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchReleaseLifecycleTest {
    private class FakeRenderer : DjScratchReleaseTransferCoordinator.Renderer {
        override var framesAccepted = 0L
            private set
        var open = false
        var openAllowed = true
        var closed = false
        var gain = 0f

        override fun open(
            contract: DjScratchPcmReleaseRenderer.Contract,
            media3OutputSilenced: Boolean,
        ): Boolean {
            open = media3OutputSilenced && openAllowed
            gain = contract.deckVolume
            return open
        }

        override fun render(tail: DjScratchReleaseTailBuffer, scratchBuffer: ByteBuffer): Boolean {
            if (!open || closed) return false
            while (tail.remainingFrames > 0) {
                scratchBuffer.clear()
                val frames = tail.drainTo(scratchBuffer)
                if (frames <= 0) return false
                framesAccepted += frames
            }
            return true
        }

        override fun awaitDrain(): Boolean = open && !closed
        override fun setGain(gain: Float): Boolean {
            if (!open || closed || !gain.isFinite() || gain !in 0f..1f) return false
            this.gain = gain
            return true
        }
        override fun isOpenOnVerifiedRoute(): Boolean = open && !closed
        override fun close() { closed = true; open = false; gain = 0f }
    }

    private class FakeHost : DjScratchReleaseLifecycle.Host {
        var currentMediaId = "track-1"
        var scratchGain = 1f
        var seeks = 0
        var lastSeekMs = -1L
        var failGain = false
        var failSeek = false
        var transitionOwnsGain = false

        override fun isCurrentMedia(deckId: String, mediaId: String): Boolean =
            deckId == "A" && currentMediaId == mediaId

        override fun setScratchGain(deckId: String, gain: Float): Boolean {
            if (failGain || transitionOwnsGain || deckId != "A") return false
            scratchGain = gain
            return true
        }

        override fun restoreScratchGain(deckId: String, gain: Float): Boolean {
            if (deckId != "A" || !gain.isFinite() || gain !in 0f..1f) return false
            scratchGain = gain
            return true
        }

        override fun currentScratchGain(deckId: String): Float? =
            if (deckId == "A") scratchGain else null

        override fun seekTo(deckId: String, positionMs: Long, expectedMediaId: String): Boolean {
            if (failSeek || !isCurrentMedia(deckId, expectedMediaId)) return false
            seeks++
            lastSeekMs = positionMs
            return true
        }
    }

    private data class Fixture(
        val lifecycle: DjScratchReleaseLifecycle,
        val host: FakeHost,
        val renderer: FakeRenderer,
        val ownership: DjScratchReleaseTailOwnership,
        val output: DjScratchReleaseTailOwnership.OutputContract,
        val rendererContract: DjScratchPcmReleaseRenderer.Contract,
        val tail: DjScratchReleaseTailBuffer,
    )

    private fun fixture(): Fixture {
        val ownership = DjScratchReleaseTailOwnership()
        val output = DjScratchReleaseTailOwnership.OutputContract(
            48_000, 2, AudioFormat.ENCODING_PCM_16BIT, 21, 7, 3L,
            DjScratchPcmReleaseRenderer.POST_DSP_PCM16_CHAIN_ID,
        )
        val rendererContract = DjScratchPcmReleaseRenderer.Contract(
            48_000, 2, 21, 7, 3L, 0.8f, output.processingChainId,
        )
        val tail = DjScratchReleaseTailBuffer(2, 64, 48_000)
        val pcm = ByteBuffer.allocateDirect(8).order(ByteOrder.LITTLE_ENDIAN)
        repeat(4) { pcm.putShort(it.toShort()) }
        pcm.flip()
        assertEquals(2, tail.append(pcm, 1_000_000L, 48_000))
        tail.seal()
        assertTrue(ownership.beginCapture(1L, "track-1", output))
        assertTrue(ownership.seal(1L, 2))
        val renderer = FakeRenderer()
        val coordinator = DjScratchReleaseTransferCoordinator(ownership, renderer)
        return Fixture(
            DjScratchReleaseLifecycle(coordinator), FakeHost(), renderer, ownership,
            output, rendererContract, tail,
        )
    }

    private fun transfer(f: Fixture) {
        assertTrue(f.lifecycle.begin(1L, "A", "track-1"))
        assertEquals(
            DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE,
            f.lifecycle.transferSealedTail(
                f.host, f.output, f.rendererContract, f.tail, ByteBuffer.allocateDirect(32),
            ),
        )
        assertEquals(0f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.open)
    }

    @Test
    fun waitsForAlignedPostSeekPcmThenCrossfadesAndReturnsOwnership() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 2_345_678L),
        )
        assertEquals(1, f.host.seeks)
        assertEquals(2_345L, f.host.lastSeekMs)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(f.host, "track-1", 2_400_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(f.host, "track-1", 2_350_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.awaitRendererDrain(f.host),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 2_350_000L, audibleMediaPositionUs = 2_345_000L,
            ),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.advanceCrossfade(f.host, 0.5f),
        )
        assertEquals(0.5f, f.host.scratchGain, 0.0001f)
        assertEquals(0.4f, f.renderer.gain, 0.0001f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.COMPLETE,
            f.lifecycle.advanceCrossfade(f.host, 1f),
        )
        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseHandoff.Phase.COMPLETE, f.lifecycle.snapshot().phase)
        assertEquals(1, f.host.seeks)
    }

    @Test
    fun hardwareDrainMayCompleteBeforePostSeekPcmAlignment() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.awaitRendererDrain(f.host),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_500_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(f.host, "track-1", 1_500_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_500_000L, audibleMediaPositionUs = 1_500_000L,
            ),
        )
    }

    @Test
    fun waitsUntilAudibleSinkClockReachesSeekTargetEvenAfterPcmAndTailDrain() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_000_000L, audibleMediaPositionUs = 950_000L,
            ),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.awaitRendererDrain(f.host),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_000_000L, audibleMediaPositionUs = 1_000_000L,
            ),
        )
    }

    @Test
    fun acceptsAudibleClockAtMaximumAllowedOvershoot() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_000_000L, audibleMediaPositionUs = 1_080_000L,
            ),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.awaitRendererDrain(f.host),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_000_000L, audibleMediaPositionUs = 1_080_000L,
            ),
        )
    }

    @Test
    fun abortsWhenAudibleClockHasPassedTheHandoffWindow() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_000_000L, audibleMediaPositionUs = 1_080_001L,
            ),
        )
        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseHandoff.Phase.ABORTED, f.lifecycle.snapshot().phase)
    }

    @Test
    fun refusesSeekUntilSealedTailHasTransferredAndMedia3IsSilenced() {
        val f = fixture()
        assertTrue(f.lifecycle.begin(1L, "A", "track-1"))
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(0, f.host.seeks)
        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
    }

    @Test
    fun mediaReplacementAbortsAndRestoresCanonicalGain() {
        val f = fixture()
        transfer(f)
        f.host.currentMediaId = "replacement"
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseHandoff.Phase.ABORTED, f.lifecycle.snapshot().phase)
    }

    @Test
    fun abortRestoresPriorScratchAttenuationRatherThanAssumingUnity() {
        val f = fixture()
        f.host.scratchGain = 0.65f
        transfer(f)
        f.host.currentMediaId = "replacement"
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(0.65f, f.host.scratchGain, 0.0001f)
        assertTrue(f.renderer.closed)
    }


    @Test
    fun rendererOpenFailureAbortsAndRestoresCanonicalGain() {
        val f = fixture()
        assertTrue(f.lifecycle.begin(1L, "A", "track-1"))
        f.renderer.openAllowed = false

        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.transferSealedTail(
                f.host, f.output, f.rendererContract, f.tail, ByteBuffer.allocateDirect(32),
            ),
        )

        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseTailOwnership.Phase.ABORTED, f.ownership.snapshot().phase)
    }

    @Test
    fun failedSeekClosesHeldRendererAndRestoresCanonicalGain() {
        val f = fixture()
        transfer(f)
        f.host.failSeek = true

        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.requestRelease(f.host, 1_234_000L),
        )

        assertEquals(0, f.host.seeks)
        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseHandoff.Phase.ABORTED, f.lifecycle.snapshot().phase)
    }


    @Test
    fun crossfadeGainOwnershipCannotBlockScratchAbortRestoration() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_234_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.observePostSeekPcm(f.host, "track-1", 1_234_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.awaitRendererDrain(f.host),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
            f.lifecycle.observePostSeekPcm(
                f.host, "track-1", 1_234_000L, audibleMediaPositionUs = 1_234_000L,
            ),
        )

        // A normal deck transition takes ownership after all release barriers.
        // The scratch ramp must abort, but cleanup must still restore its factor.
        f.host.transitionOwnsGain = true
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.advanceCrossfade(f.host, 0.5f),
        )

        assertEquals(1f, f.host.scratchGain, 0f)
        assertTrue(f.renderer.closed)
        assertEquals(DjScratchReleaseHandoff.Phase.ABORTED, f.lifecycle.snapshot().phase)
    }

    @Test
    fun seekIsIssuedOnlyOncePerReleaseGeneration() {
        val f = fixture()
        transfer(f)
        assertEquals(
            DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT,
            f.lifecycle.requestRelease(f.host, 1_000_000L),
        )
        assertEquals(
            DjScratchReleaseLifecycle.Result.ABORTED,
            f.lifecycle.requestRelease(f.host, 1_500_000L),
        )
        assertEquals(1, f.host.seeks)
        assertFalse(f.renderer.open)
    }
}
