package com.aetherion.resonate.dsp

import java.nio.ByteBuffer

/**
 * Bridges the Android AudioTrack renderer into the release-transfer coordinator.
 * The adapter adds no buffering or threading: all calls remain on the coordinator's
 * non-realtime control thread.
 */
internal class DjScratchPcmReleaseRendererAdapter(
    private val delegate: DjScratchPcmReleaseRenderer,
) : DjScratchReleaseTransferCoordinator.Renderer {
    override val framesAccepted: Long
        get() = delegate.framesAcceptedByOutput

    override fun open(
        contract: DjScratchPcmReleaseRenderer.Contract,
        media3OutputSilenced: Boolean,
    ): Boolean = delegate.open(contract, media3OutputSilenced)

    override fun render(
        tail: DjScratchReleaseTailBuffer,
        scratchBuffer: ByteBuffer,
    ): Boolean = delegate.renderSealedTail(tail, scratchBuffer)

    override fun awaitDrain(): Boolean = delegate.awaitPlaybackDrain()

    override fun setGain(gain: Float): Boolean = delegate.setOutputGain(gain)

    override fun isOpenOnVerifiedRoute(): Boolean = delegate.isOpenOnVerifiedRoute()

    override fun close() = delegate.close()
}
