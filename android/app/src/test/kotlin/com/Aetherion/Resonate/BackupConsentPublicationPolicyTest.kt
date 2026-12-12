package com.Aetherion.Resonate

import org.junit.Assert.assertThrows
import org.junit.Test

class BackupConsentPublicationPolicyTest {
    private fun validate(
        automaticRequired: Boolean = true,
        automaticGranted: Boolean = true,
        expectedConsentRevision: String = "10",
        currentConsentRevision: String = "10",
        progressRequired: Boolean = false,
        progressGranted: Boolean = true,
        expectedProgressRevision: String = "20",
        currentProgressRevision: String = "20",
        destinationUnchanged: Boolean = true,
        passphraseUnchanged: Boolean = true,
    ) = BackupConsentPublicationPolicy.validate(
        automaticConsentRequired = automaticRequired,
        automaticConsentGranted = automaticGranted,
        expectedConsentRevision = expectedConsentRevision,
        currentConsentRevision = currentConsentRevision,
        progressConsentRequired = progressRequired,
        progressConsentGranted = progressGranted,
        expectedProgressRevision = expectedProgressRevision,
        currentProgressRevision = currentProgressRevision,
        destinationUnchanged = destinationUnchanged,
        passphraseUnchanged = passphraseUnchanged,
    )

    @Test
    fun automaticConsentRevokedDuringSnapshotRejectsPublication() {
        assertThrows(IllegalArgumentException::class.java) {
            validate(automaticGranted = false)
        }
    }

    @Test
    fun quickOffOnConsentCycleRejectsOldSnapshotGeneration() {
        assertThrows(IllegalArgumentException::class.java) {
            validate(currentConsentRevision = "11")
        }
    }

    @Test
    fun progressConsentRevokedDuringSnapshotRejectsPublication() {
        assertThrows(IllegalArgumentException::class.java) {
            validate(progressRequired = true, progressGranted = false)
        }
    }

    @Test
    fun progressConsentOffOnCycleRejectsOldSnapshotGeneration() {
        assertThrows(IllegalArgumentException::class.java) {
            validate(progressRequired = true, currentProgressRevision = "21")
        }
    }

    @Test
    fun explicitManualBackupDoesNotRequireAutomaticConsent() {
        validate(automaticRequired = false, automaticGranted = false)
    }

    @Test
    fun changedDestinationOrRecoveryPassphraseRejectsPublication() {
        assertThrows(IllegalArgumentException::class.java) {
            validate(destinationUnchanged = false)
        }
        assertThrows(IllegalArgumentException::class.java) {
            validate(passphraseUnchanged = false)
        }
    }
}
