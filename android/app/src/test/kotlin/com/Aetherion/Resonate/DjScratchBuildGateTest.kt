package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Test

class ScratchBuildGateTest {
    @Test
    fun standardBranchBuildKeepsAudibleScratchDisabledUntilValidated() {
        assertFalse(BuildConfig.ENABLE_DJ_SCRATCH_TESTING)
    }
}
