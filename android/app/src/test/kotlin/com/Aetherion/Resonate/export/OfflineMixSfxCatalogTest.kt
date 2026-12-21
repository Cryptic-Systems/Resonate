package com.Aetherion.Resonate.export

import java.security.MessageDigest
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixSfxCatalogTest {
    @Test
    fun approvedAssetsCarryPositiveBoundedDurations() {
        assertTrue(OfflineMixSfxCatalog.APPROVED_ASSETS.isNotEmpty())
        assertTrue(OfflineMixSfxCatalog.APPROVED_ASSETS.values.all {
            it.durationMs in 1..10_000
        })
    }

    @Test
    fun acceptsExactLengthAndSha256() {
        val bytes = byteArrayOf(1, 2, 3, 4, 5)
        OfflineMixSfxCatalog.verifyBytes(bytes, sha256(bytes), bytes.size)
    }

    @Test
    fun rejectsChangedLength() {
        val bytes = byteArrayOf(1, 2, 3, 4, 5)
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixSfxCatalog.verifyBytes(bytes, sha256(bytes), bytes.size - 1)
        }
    }

    @Test
    fun rejectsChangedContentWithSameLength() {
        val expected = byteArrayOf(1, 2, 3, 4, 5)
        val changed = byteArrayOf(1, 2, 3, 4, 6)
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixSfxCatalog.verifyBytes(changed, sha256(expected), expected.size)
        }
    }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") {
            (it.toInt() and 0xff).toString(16).padStart(2, '0')
        }
}
