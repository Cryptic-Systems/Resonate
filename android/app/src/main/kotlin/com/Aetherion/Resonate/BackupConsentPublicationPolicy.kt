package com.Aetherion.Resonate

/**
 * Last-moment publication guard shared by manual and WorkManager snapshots.
 * Revisions detect consent being revoked and re-enabled while a large backup
 * is being written, even if the final boolean value is true again.
 */
internal object BackupConsentPublicationPolicy {
    fun validate(
        automaticConsentRequired: Boolean,
        automaticConsentGranted: Boolean,
        expectedConsentRevision: String,
        currentConsentRevision: String,
        progressConsentRequired: Boolean,
        progressConsentGranted: Boolean,
        expectedProgressRevision: String,
        currentProgressRevision: String,
        destinationUnchanged: Boolean,
        passphraseUnchanged: Boolean,
    ) {
        require(!automaticConsentRequired || automaticConsentGranted) {
            "Automatic backup consent was revoked before publication."
        }
        require(!automaticConsentRequired || expectedConsentRevision == currentConsentRevision) {
            "Automatic backup consent changed while this snapshot was being created."
        }
        require(!progressConsentRequired || progressConsentGranted) {
            "Progress backup consent was revoked before publication."
        }
        require(!progressConsentRequired || expectedProgressRevision == currentProgressRevision) {
            "Progress backup consent changed while this snapshot was being created."
        }
        require(destinationUnchanged) {
            "The backup destination changed before publication."
        }
        require(passphraseUnchanged) {
            "The recovery passphrase changed before publication."
        }
    }
}
