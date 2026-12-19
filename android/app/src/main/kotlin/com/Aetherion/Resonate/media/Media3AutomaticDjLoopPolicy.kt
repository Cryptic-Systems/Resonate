package com.Aetherion.Resonate.media

/**
 * Small deterministic policy for bounded automatic loop repeats.
 *
 * A null remaining count is reserved for the existing manual DJ loop, whose
 * repeat behavior must remain unchanged. Automatic callers are limited to
 * one or two repeats.
 */
internal object Media3AutomaticDjLoopPolicy {
    fun isValidRepeatCount(repeatCount: Int): Boolean = repeatCount in 1..2

    fun shouldRepeat(remainingAutomaticRepeats: Int?): Boolean =
        remainingAutomaticRepeats == null || remainingAutomaticRepeats > 0

    fun remainingAfterWrap(remainingAutomaticRepeats: Int?): Int? =
        remainingAutomaticRepeats?.minus(1)
}
