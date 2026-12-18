package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SelectedFolderPathPolicyTest {
    private val music = setOf("Music/")

    @Test fun includesSelectedFolderAndDescendants() {
        assertTrue(SelectedFolderPathPolicy.matches("Music/", music))
        assertTrue(SelectedFolderPathPolicy.matches("Music/Albums/Live/", music))
    }

    @Test fun rejectsSiblingAndSimilarlyNamedFolders() {
        assertFalse(SelectedFolderPathPolicy.matches("MusicBackup/", music))
        assertFalse(SelectedFolderPathPolicy.matches("Podcasts/Music/", music))
        assertFalse(SelectedFolderPathPolicy.matches("NotMusic/Albums/", music))
    }

    @Test fun rejectsMissingRelativePathInsteadOfGuessingFromAbsolutePath() {
        assertFalse(SelectedFolderPathPolicy.matches(null, music))
        assertFalse(SelectedFolderPathPolicy.matches("", music))
    }

    @Test fun rootSelectionIncludesAllRelativePaths() {
        assertTrue(SelectedFolderPathPolicy.matches("Downloads/", setOf("")))
        assertTrue(SelectedFolderPathPolicy.matches(null, setOf("")))
    }

    @Test fun normalizesSeparatorsAndPrefixBoundaries() {
        assertTrue(SelectedFolderPathPolicy.matches("\\Music\\Albums\\", music))
        assertFalse(SelectedFolderPathPolicy.matches("Music2/Albums/", music))
    }
}
