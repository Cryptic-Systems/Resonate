package com.Aetherion.Resonate.media

import kotlin.math.min

/** Bounded gain envelope for an optional SFX layered over a Transition Studio preview. */
object Media3TransitionPreviewSfxEnvelope {
    /** Keep the isolated preview owner alive until both music and SFX tail finish. */
    fun shouldKeepPreviewAlive(
        musicComplete: Boolean,
        sfxPending: Boolean,
        sfxActive: Boolean,
    ): Boolean = !musicComplete || sfxPending || sfxActive

    fun gain(
        elapsedMs: Long,
        durationMs: Long,
        baseGain: Double,
        fadeInMs: Long,
        fadeOutMs: Long,
    ): Double {
        require(durationMs > 0L)
        require(baseGain.isFinite() && baseGain in 0.0..0.12)
        require(fadeInMs in 0L..durationMs)
        require(fadeOutMs in 0L..durationMs)
        require(fadeInMs <= durationMs - fadeOutMs)
        val elapsed = elapsedMs.coerceIn(0L, durationMs)
        val fadeIn = if (fadeInMs == 0L) 1.0 else
            (elapsed.toDouble() / fadeInMs.toDouble()).coerceIn(0.0, 1.0)
        val remaining = durationMs - elapsed
        val fadeOut = if (fadeOutMs == 0L) 1.0 else
            (remaining.toDouble() / fadeOutMs.toDouble()).coerceIn(0.0, 1.0)
        return baseGain * min(fadeIn, fadeOut)
    }
}
