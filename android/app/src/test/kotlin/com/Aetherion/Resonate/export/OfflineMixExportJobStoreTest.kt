package com.Aetherion.Resonate.export

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixExportJobStoreTest {
    @Test
    fun acceptsCanonicalUuidAndRejectsMalformedIdentifiers() {
        assertTrue(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-44665544000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-z716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400e29b41d4a716446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("../550e8400-e29b-41d4-a716-446655440000"))
    }
}
