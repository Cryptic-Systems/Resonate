package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Test

class DjScratchBuildGateTest {
    @Test
    fun productionDebugVariantKeepsAudibleScratchDisabled() {
        assertFalse(BuildConfig.ENABLE_DJ_SCRATCH_TESTING)
    }
}
