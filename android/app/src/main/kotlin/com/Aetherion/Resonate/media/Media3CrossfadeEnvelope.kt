package com.Aetherion.Resonate.media

import kotlin.math.cos
import kotlin.math.sin

/**
 * Canonical gain laws for the selectable two-deck crossfade curves.
 *
 * Non-equal-power curves use complementary amplitude envelopes. Equal-power
 * uses the trigonometric pair to maintain approximately constant perceived
 * loudness for uncorrelated programme material.
 */
internal object Media3CrossfadeEnvelope {
    val supportedCurves = setOf("linear", "equal_power", "ease_in", "ease_out", "ease_in_out")

    fun gains(progress: Float): Pair<Float, Float> = gains(progress, "equal_power")

    fun gains(progress: Float, curve: String): Pair<Float, Float> {
        val t = if (progress.isFinite()) progress.coerceIn(0f, 1f) else 0f
        if (curve == "equal_power") {
            val angle = t * Math.PI.toFloat() / 2f
            return cos(angle).coerceIn(0f, 1f) to sin(angle).coerceIn(0f, 1f)
        }
        val incoming = when (curve) {
            "linear" -> t
            "ease_in" -> t * t
            "ease_out" -> 1f - (1f - t) * (1f - t)
            "ease_in_out" -> t * t * (3f - 2f * t)
            else -> t
        }.coerceIn(0f, 1f)
        return (1f - incoming) to incoming
    }

    fun restorationProgress(startProgress: Float, elapsedFraction: Float): Float {
        val start = if (startProgress.isFinite()) startProgress.coerceIn(0f, 1f) else 0f
        val elapsed = if (elapsedFraction.isFinite()) elapsedFraction.coerceIn(0f, 1f) else 1f
        return (start * (1f - elapsed)).coerceIn(0f, 1f)
    }

    fun shouldAdvanceRamp(generationMatches: Boolean, status: String): Boolean =
        generationMatches && status == "fading"

    fun shouldRestoreCancelledGain(
        generationMatches: Boolean,
        canonicalDeckMatches: Boolean,
    ): Boolean = generationMatches && canonicalDeckMatches
}
