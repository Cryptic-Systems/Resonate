package com.Aetherion.Resonate.export

import org.junit.Assert.assertThrows
import org.junit.Test

class OfflineMixDisplayNameTest {
    @Test
    fun acceptsNormalAndCaseInsensitiveMp3Names() {
        OfflineMixDisplayName.requireValid("Night Drive Mix.mp3")
        OfflineMixDisplayName.requireValid("Resonate DJ Mix.MP3")
    }

    @Test
    fun rejectsPathSeparatorsAndControlCharacters() {
        listOf("../mix.mp3", "folder\\\\mix.mp3", "mix\nname.mp3", "mix\u007fname.mp3").forEach { name ->
            assertThrows(IllegalArgumentException::class.java) {
                OfflineMixDisplayName.requireValid(name)
            }
        }
    }

    @Test
    fun rejectsEmptyDotAndTrailingDotOrSpaceNames() {
        listOf(".mp3", "..mp3", " .mp3", "mix .mp3", "mix..mp3").forEach { name ->
            assertThrows(IllegalArgumentException::class.java) {
                OfflineMixDisplayName.requireValid(name)
            }
        }
    }

    @Test
    fun rejectsNamesBeyondFilesystemSafeUtf8Bound() {
        assertThrows(IllegalArgumentException::class.java) {
            OfflineMixDisplayName.requireValid("${"a".repeat(178)}.mp3")
        }
    }
}
