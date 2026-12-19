# Resonate Privacy Policy

**Last updated: 2 December 2026**

Resonate is a local-first music player. This policy describes the current Android app behavior in the reviewed Resonate source. It should be kept in sync with each release and with the final Google Play Data safety declaration.

## Information Resonate processes

### Music library and playback

When you grant media-library access, Resonate reads compatible audio files and their metadata so it can display and play your local library. Playback, playlists, favorites, queue state, listening history, DJ analysis, waveform data, equalizer preferences, and other app settings are processed and stored locally on your device.

Resonate does not upload your music files as part of library scanning, playback, analysis, or its backup feature.

### Optional playback visualization

Android requires the `RECORD_AUDIO` permission for its playback-visualizer API. Resonate requests this permission only after you choose **Allow playback spectrum access** in Visualization & Orb settings. The visualizer reads a limited frequency spectrum from audio playing through Resonate. It is not used to record ambient microphone conversations, and Resonate does not save or upload microphone recordings. You can deny this permission without affecting music playback or library access.

### Diagnostics

Resonate keeps a bounded diagnostic history locally to help investigate playback and analysis problems. Depending on the events recorded, a diagnostic export can contain event timestamps, app and playback state, track titles and identifiers, queue details, playback positions, local media file paths, error messages, and stack traces.

Diagnostics are not automatically sent to Resonate. If you choose to export a diagnostic report, Android asks you to select a destination. Review the report before sharing it because it may reveal information about your music library or device.

### Backups

Resonate's backup feature writes app configuration to a folder that you choose through Android's Storage Access Framework. A separate, optional **Include analysis & listening progress** choice is required before progress data is added. Depending on the selected backup type, this can include the local library database (track metadata, BPM/key results, DJ analysis profiles, waveform progress, playlists, favorites, and listening history), the saved playback queue, learned per-track EQ memory, DJ hot cues and transition presets/outcomes, generated-mix metadata, long-form and seek/replay learning, and compact Intelligence listening patterns, feedback, and decision history. These learned and history items are excluded from settings-only backups and are included only when you enable progress backup. Backups never include original music files or audio recordings. Device-specific media paths, folder grants, and permission state are not restored from portable settings. Resonate accesses only the folders you select and the corresponding Android-granted URI permissions.

The Android app currently allows Android system backup. Depending on your device, Google account, and Android backup settings, Android may include eligible app-private data in its own device backup. This system-managed backup is separate from Resonate's user-selected backup feature and is controlled by Android and your device settings.

## Permissions

- **Music and audio access:** used to find and read audio files for your library.
- **Microphone / `RECORD_AUDIO`:** optional; used only for playback-spectrum visualization after an explicit in-app action.
- **Notifications:** optional; used for app notifications and playback controls where supported.
- **Foreground playback service and wake lock:** used to keep user-requested music playback running when the app is not on screen.
- **Selected folders:** access is limited to folders you choose. You can revoke folder access in Android settings.

Resonate does not request all-files access or exact-alarm permissions.

## Sharing and network use

The reviewed app source does not implement an account system, advertising, or third-party analytics service. Core music playback, library analysis, recommendations, and backup generation are designed to work locally. Resonate does not automatically transmit diagnostic reports, music files, or backup archives. If a future version adds an online service or a third-party SDK that collects or transmits data, this policy and the Play Store Data safety declaration must be updated before release.

## Data retention and deletion

App data remains in Resonate's private storage until you clear it, reset the relevant feature, or uninstall the app, subject to Android's own backup and restore behavior. Files exported to a folder you selected remain there until you delete them. Android may remove persisted folder access if you revoke it or uninstall the app.

To remove exported backups or diagnostic reports, delete those files from the destination you selected. To remove app-private data, use Android's app storage controls or uninstall Resonate. Also review your Android system-backup settings if you do not want eligible app data included in device backup.

## Changes to this policy

This policy may be updated when Resonate's permissions, data handling, dependencies, or features change. The date at the top indicates the latest revision.
