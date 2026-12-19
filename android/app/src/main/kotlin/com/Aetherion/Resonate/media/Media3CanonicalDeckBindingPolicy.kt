package com.Aetherion.Resonate.media

import kotlin.math.abs

/** Confirms that a MediaController observes the physical deck currently owned by MediaSession. */
internal object Media3CanonicalDeckBindingPolicy {
    private const val POSITION_TOLERANCE_MS = 1_000L

    fun matches(
        controllerMediaId: String?,
        controllerUri: String?,
        controllerIndex: Int,
        controllerPositionMs: Long,
        activeDeckMediaId: String?,
        activeDeckUri: String?,
        activeDeckIndex: Int,
        activeDeckPositionMs: Long,
    ): Boolean =
        controllerMediaId == activeDeckMediaId &&
            controllerUri == activeDeckUri &&
            controllerIndex == activeDeckIndex &&
            abs(controllerPositionMs - activeDeckPositionMs) <= POSITION_TOLERANCE_MS
}
