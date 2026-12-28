package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.cos
import kotlin.math.sin

class Media3GainPolicyTest {
    @Test
    fun djChannelGainComposesWithCrossfaderAndMasterWithoutChangingPartner() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)

        assertEquals(0.4f, policy.djDeckVolume(0.5f, 1f), 0.0001f)
        assertEquals(0.2f, policy.djDeckVolume(0.5f, 0.5f), 0.0001f)
        assertEquals(0f, policy.djDeckVolume(0f, 0.75f), 0f)
        assertEquals(0.8f, policy.djDeckVolume(1f, 1f), 0.0001f)
    }

    @Test
    fun nativeFocusDuckComposesWithoutBeingOverwrittenByUserGainUpdates() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        assertTrue(
            policy.setGainFactors(
                trackLevel = 0.9f,
                preamp = 1f,
                sleepFade = 0.75f,
                focusDuck = 0.8f,
            ),
        )
        assertTrue(policy.setSystemFocusDuckGain(0.18f))
        val ducked = 0.8f * 0.9f * 0.75f * 0.8f * 0.18f
        assertEquals(ducked, policy.activeVolume(), 0.0001f)

        assertTrue(
            policy.setGainFactors(
                trackLevel = 0.7f,
                preamp = 1f,
                sleepFade = 0.5f,
                focusDuck = 0.6f,
            ),
        )
        assertEquals(0.8f * 0.7f * 0.5f * 0.6f * 0.18f, policy.activeVolume(), 0.0001f)

        assertTrue(policy.setSystemFocusDuckGain(1f))
        assertEquals(0.8f * 0.7f * 0.5f * 0.6f, policy.activeVolume(), 0.0001f)
        assertFalse(policy.setSystemFocusDuckGain(Float.NaN))
    }

    @Test
    fun masterVolumeScalesBothDecksDuringFade() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.4f)
        policy.setCrossfadeGains(active = 0.6f, standby = 0.8f)

        assertEquals(0.24f, policy.activeVolume(), 0.0001f)
        assertEquals(0.32f, policy.standbyVolume(), 0.0001f)
    }

    @Test
    fun changingMasterVolumeDuringFadePreservesEnvelope() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.7f)
        policy.setCrossfadeGains(active = cos(Math.PI.toFloat() / 4f), standby = sin(Math.PI.toFloat() / 4f))

        assertTrue(policy.setMasterVolume(0.25f))
        assertEquals(0.25f * cos(Math.PI.toFloat() / 4f), policy.activeVolume(), 0.0001f)
        assertEquals(0.25f * sin(Math.PI.toFloat() / 4f), policy.standbyVolume(), 0.0001f)
    }

    @Test
    fun resetAfterCompletionOrCancellationRestoresComposedBaseGain() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.35f)
        assertTrue(policy.setGainFactors(trackLevel = 0.8f, preamp = 0.5f, sleepFade = 0.6f, focusDuck = 0.5f))
        policy.setCrossfadeGains(active = 0f, standby = 1f)

        policy.resetDecks()

        assertEquals(0.35f * 0.8f * 0.5f * 0.6f * 0.5f, policy.activeVolume(), 0.0001f)
        assertEquals(0f, policy.standbyVolume(), 0f)
    }

    @Test
    fun gainFactorsComposeWithCrossfadeOnBothDecks() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        assertTrue(policy.setGainFactors(trackLevel = 0.5f, preamp = 0.8f, sleepFade = 0.75f, focusDuck = 0.5f))
        policy.setCrossfadeGains(active = 0.6f, standby = 0.8f)

        val base = 0.8f * 0.5f * 0.8f * 0.75f * 0.5f
        assertEquals(base * 0.6f, policy.activeVolume(), 0.0001f)
        assertEquals(base * 0.8f, policy.standbyVolume(), 0.0001f)
    }

    @Test
    fun preampCanBoostWhileFinalDeckOutputRemainsCapped() {
        val policy = Media3GainPolicy(initialMasterVolume = 1f)
        assertTrue(policy.setGainFactors(trackLevel = 0.25f, preamp = 2f, sleepFade = 1f, focusDuck = 1f))
        assertEquals(0.5f, policy.activeVolume(), 0.0001f)
        assertFalse(policy.setGainFactors(trackLevel = 1f, preamp = 4.1f, sleepFade = 1f, focusDuck = 1f))
        assertEquals(0.5f, policy.activeVolume(), 0f)

        assertTrue(policy.setGainFactors(trackLevel = 1f, preamp = 4f, sleepFade = 1f, focusDuck = 1f))
        assertEquals(1f, policy.activeVolume(), 0f)
    }

    @Test
    fun invalidGainFactorUpdateIsRejectedAtomically() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.5f)
        assertTrue(policy.setGainFactors(trackLevel = 0.7f, preamp = 0.8f, sleepFade = 0.9f, focusDuck = 1f))
        val before = policy.activeVolume()

        assertFalse(policy.setGainFactors(trackLevel = 0.2f, preamp = Float.NaN, sleepFade = 0.1f, focusDuck = 0.3f))
        assertEquals(before, policy.activeVolume(), 0f)
        assertFalse(policy.setGainFactors(trackLevel = 1.1f, preamp = 1f, sleepFade = 1f, focusDuck = 1f))
        assertFalse(policy.setGainFactors(trackLevel = 1f, preamp = -0.1f, sleepFade = 1f, focusDuck = 1f))
    }

    @Test
    fun previewDuckOnlyLowersCanonicalActiveDeckAndRestoresItsGain() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        policy.setCrossfadeGains(active = 1f, standby = 0f)
        assertTrue(policy.setPreviewDuckGain(0.22f))
        assertEquals(0.176f, policy.activeVolume(), 0.0001f)
        assertEquals(0f, policy.standbyVolume(), 0f)
        assertFalse(policy.setPreviewDuckGain(Float.NaN))
        assertEquals(0.176f, policy.activeVolume(), 0.0001f)
        assertTrue(policy.setPreviewDuckGain(1f))
        assertEquals(0.8f, policy.activeVolume(), 0.0001f)
    }

    @Test
    fun masterVolumeIsClampedAndNonFiniteUpdatesAreRejected() {
        val policy = Media3GainPolicy(initialMasterVolume = 1.5f)
        assertEquals(1f, policy.masterVolume, 0f)

        assertFalse(policy.setMasterVolume(Float.NaN))
        assertFalse(policy.setMasterVolume(Float.POSITIVE_INFINITY))
        assertTrue(policy.setMasterVolume(-0.5f))
        assertEquals(0f, policy.masterVolume, 0f)
    }

    @Test
    fun scratchAttenuationComposesWithoutChangingThePartnerDeck() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        assertEquals(0.24f, policy.djDeckVolume(0.5f, 0.75f, 0.8f), 0.0001f)
        assertEquals(0.4f, policy.djDeckVolume(0.5f, 1f, 1f), 0.0001f)
        assertEquals(0f, policy.djDeckVolume(0.5f, 1f, 0f), 0f)
    }

    @Test
    fun scratchAttenuationAlsoComposesWithNormalActiveAndStandbyVolumes() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.6f)
        policy.setCrossfadeGains(active = 0.5f, standby = 0.75f)

        assertEquals(0.15f, policy.activeVolume(scratchGain = 0.5f), 0.0001f)
        assertEquals(0.45f, policy.standbyVolume(scratchGain = 1f), 0.0001f)
        assertEquals(0f, policy.activeVolume(scratchGain = 0f), 0f)
    }

    @Test
    fun automaticPairGainComposesIndependentlyWithMasterCrossfadeAndChannelGain() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        assertTrue(policy.setAutomaticDjPairGains(active = 1f, standby = 0.5f))
        policy.setCrossfadeGains(active = 0.5f, standby = 0.75f)

        assertEquals(0.4f, policy.activeVolume(), 0.0001f)
        assertEquals(0.3f, policy.standbyVolume(), 0.0001f)
        assertEquals(0.2f, policy.djDeckVolume(0.5f, 0.5f, 1f, 1f), 0.0001f)
        assertEquals(0.2f, policy.djDeckVolume(0.5f, 1f, 1f, 0.5f), 0.0001f)
    }

    @Test
    fun invalidAutomaticPairGainIsRejectedAtomicallyAndCanBeCleared() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.8f)
        assertTrue(policy.setAutomaticDjPairGains(active = 1f, standby = 0.75f))
        assertFalse(policy.setAutomaticDjPairGains(active = Float.NaN, standby = 1f))
        assertEquals(0.75f, policy.standbyDjPairGain, 0.0001f)

        policy.clearAutomaticDjPairGains()
        assertEquals(0.8f, policy.activeVolume(), 0.0001f)
    }

    @Test
    fun invalidScratchAttenuationCannotChangeOtherGainFactors() {
        val policy = Media3GainPolicy(initialMasterVolume = 0.5f)
        assertEquals(0f, policy.djDeckVolume(0.5f, 1f, Float.NaN), 0f)
        assertEquals(0.25f, policy.djDeckVolume(0.5f, 1f, 1f), 0f)
    }
}
