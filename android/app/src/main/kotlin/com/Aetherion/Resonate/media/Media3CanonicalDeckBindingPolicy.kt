package com.Aetherion.Resonate.media

/** Confirms that a MediaController observes the physical deck currently owned by MediaSession. */
internal object Media3CanonicalDeckBindingPolicy {
    fun matches(
        controllerMediaId: String?,
        controllerUri: String?,
        controllerIndex: Int,
        activeDeckMediaId: String?,
        activeDeckUri: String?,
        activeDeckIndex: Int,
    ): Boolean =
        controllerMediaId == activeDeckMediaId &&
            controllerUri == activeDeckUri &&
            controllerIndex == activeDeckIndex
}
