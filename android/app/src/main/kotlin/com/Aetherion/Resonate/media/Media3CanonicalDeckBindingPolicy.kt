package com.Aetherion.Resonate.media

/** Confirms that a MediaController observes the physical deck currently owned by MediaSession. */
internal object Media3CanonicalDeckBindingPolicy {
    fun matches(
        controllerMediaId: String?,
        controllerIndex: Int,
        activeDeckMediaId: String?,
        activeDeckIndex: Int,
    ): Boolean =
        controllerMediaId == activeDeckMediaId &&
            controllerIndex == activeDeckIndex
}
