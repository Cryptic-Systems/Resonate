package com.Aetherion.Resonate

import org.junit.Assert.assertTrue
import org.junit.Test

class ScratchBuildGateTest {
    @Test
    fun debugBuildEnablesPcmScratchForDeviceValidation() {
        assertTrue(BuildConfig.DEBUG)
        assertTrue(BuildConfig.ENABLE_DJ_SCRATCH_TESTING)
    }
}
