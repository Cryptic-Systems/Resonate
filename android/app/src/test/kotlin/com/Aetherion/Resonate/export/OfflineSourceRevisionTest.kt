package com.Aetherion.Resonate.export

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineSourceRevisionTest {
    @Test
    fun acceptsUnchangedSourceRevision() {
        assertTrue(OfflineSourceRevision.matches("file:4096:12345", "file:4096:12345"))
    }

    @Test
    fun rejectsChangedSourceRevision() {
        assertFalse(OfflineSourceRevision.matches("file:4096:12345", "file:8192:12346"))
    }

    @Test
    fun rejectsRevisionThatBecomesUnavailableAfterDecode() {
        assertFalse(OfflineSourceRevision.matches("content:4096:12345", null))
    }
}
