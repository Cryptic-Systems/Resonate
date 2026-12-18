package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SelectedFolderPathPolicyTest {
    private val primaryMusic = mapOf("external_primary" to setOf("Music/"))
    private val removableMusic = mapOf("ABCD-1234" to setOf("Music/"))

    @Test fun includesSelectedFolderAndDescendantsOnSelectedVolume() {
        assertTrue(SelectedFolderPathPolicy.matches("Music/", "external_primary", primaryMusic))
        assertTrue(SelectedFolderPathPolicy.matches("Music/Albums/Live/", "external_primary", primaryMusic))
    }

    @Test fun rejectsSameRelativePathOnAnotherVolume() {
        assertFalse(SelectedFolderPathPolicy.matches("Music/Albums/", "ABCD-1234", primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Music/Albums/", "external_primary", removableMusic))
    }

    @Test fun matchesRemovableVolumeOnlyWhenThatVolumeWasSelected() {
        assertTrue(SelectedFolderPathPolicy.matches("Music/Albums/", "ABCD-1234", removableMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Music/Albums/", "OTHER-VOLUME", removableMusic))
    }

    @Test fun rejectsSiblingAndSimilarlyNamedFolders() {
        assertFalse(SelectedFolderPathPolicy.matches("MusicBackup/", "external_primary", primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Podcasts/Music/", "external_primary", primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("NotMusic/Albums/", "external_primary", primaryMusic))
    }

    @Test fun rejectsMissingPathOrVolumeForNonRootSelection() {
        assertFalse(SelectedFolderPathPolicy.matches(null, "external_primary", primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Music/", null, primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Music/", "OTHER", primaryMusic))
    }

    @Test fun rootSelectionIncludesEveryRelativePathOnOnlyItsVolume() {
        val root = mapOf("external_primary" to setOf(""))
        assertTrue(SelectedFolderPathPolicy.matches("Downloads/", "external_primary", root))
        assertTrue(SelectedFolderPathPolicy.matches(null, "external_primary", root))
        assertFalse(SelectedFolderPathPolicy.matches("Downloads/", "ABCD-1234", root))
    }

    @Test fun normalizesSeparatorsAndPrefixBoundaries() {
        assertTrue(SelectedFolderPathPolicy.matches("\\Music\\Albums\\", "external_primary", primaryMusic))
        assertFalse(SelectedFolderPathPolicy.matches("Music2/Albums/", "external_primary", primaryMusic))
    }
}
