# Resonate reliability and recovery plan

**Last reviewed:** 2 December 2026  
**Release objective:** January to mid-February 2027 (provisional; reliability gates take precedence)  
**Status:** Active engineering plan, not a claim that every item is complete.

This document records the current reliability posture, the Android/Google Play hardening decisions, and the order of work toward a dependable first public release.

## Release philosophy

Resonate should be reliable before it is feature-complete. The release window is a planning target, not a reason to waive testing or ship known data-loss, playback, restore, or lifecycle defects.

Priorities, in order:

1. Protect user data and make backup/restore dependable.
2. Keep core playback stable across foreground/background transitions, seeking, task removal, audio interruptions, and process recreation.
3. Make settings, library analysis, and DJ features recoverable and resilient to interruptions.
4. Keep permissions, Android services, privacy disclosures, and Play Console declarations aligned with actual behavior.
5. Complete device testing, upgrade testing, and Play pre-launch review before production rollout.

## Google Play / Android decisions recorded

- The Android app explicitly targets API 36 (Android 16).
- Release signing must use a dedicated upload keystore. The Android debug key must never sign a production release.
- CI publishes release and debug APKs as separate artifacts on normal runs. Play AAB generation is available only through a manual workflow dispatch with the `build_play_aab` input enabled; it is off by default and uploads to a separate artifact. Release APK output remains unsigned unless the dedicated upload keystore is configured.
- Keep the existing application ID `com.Aetherion.Resonate` and preserve the signing identity for upgrades.
- Media3's `mediaPlayback` foreground service is retained for user-requested audio playback.
- Optional DJ library analysis does not use a foreground service. Idle scans and waveform work run in bounded foreground batches and pause when the app backgrounds or playback starts. Deck-priority analysis is constrained to appropriate foreground opportunities.
- Do not reintroduce `dataSync` or `specialUse` for optional, deferrable analysis without redesigning the work and reviewing current Android and Play policy.
- Do not request all-files access, exact alarms, write-settings access, image/video media permissions, or special-use/data-sync foreground-service permissions for the current feature set.
- Audio-library access uses Android media permissions; user-selected folders use persisted Storage Access Framework URI grants.
- Playback-spectrum access is optional and requested only after an explicit user action. Playback must not trigger the microphone permission prompt.
- Notifications and visualization permission denial must not block core music playback.
- A privacy policy is bundled and linked in About. Before publication, move its URL to a stable public location (normally the merged `main` branch or a hosted policy) and use the same URL in Play Console.
- The final merged manifest and AAB must be audited; source-manifest review alone is insufficient.

## Android permission baseline

The current source manifest is intentionally narrow: core audio-library access plus the playback service's platform requirements, with visualization and notification capabilities kept optional. The detailed permission-by-permission purpose, denial behavior, and exclusions are maintained in `GOOGLE_PLAY_RELEASE_CHECKLIST.md`.

The implementation must preserve these boundaries:
- A granted audio-library permission is sufficient for core MediaStore library access and normal playback. Microphone/visualizer and notification grants are independent.
- SAF folder and backup access comes from persisted user-selected URI grants, not broad storage permissions. Backup writes require both read and write grants; music-folder reads require a read grant.
- Bluetooth route classification uses Android audio-device information and the Media3 media session. Do not add Bluetooth scan/connect permissions unless a future feature actually performs pairing, discovery, or direct Bluetooth-device operations.
- System media-volume control uses `MODIFY_AUDIO_SETTINGS`; do not request the special `WRITE_SETTINGS` app-op.
- Weekly backup remains WorkManager-based and inexact; do not request exact-alarm access.
- Every SDK/dependency upgrade must be followed by a merged-release-manifest diff and a review of any newly contributed permissions before release.

## Current backup and recovery implementation

The current implementation already contains substantial backup infrastructure:

- `ResonateBackupService` stores configuration snapshots through the Android document-tree / Storage Access Framework grant.
- A user can choose the destination folder; Android read/write URI permission is persisted and used for later backup operations.
- Configuration includes portable general settings, DSP/equalizer settings and custom presets, Intelligence settings, and mix preferences.
- Optional progress data includes the library SQLite database plus the saved playback queue (`playback_queue_song_ids` and `playback_queue_index`; older `last_queue_*` keys remain supported), learned EQ memory, DJ hot cues and transition learning/presets, generated-mix metadata, long-form and seek/replay learning, Intelligence feedback/avoided artists, compact listening-pattern memory, and Companion decision history. Queue persistence now signals a progress mutation so queue-only changes are eligible for consent-gated backups. These are excluded from settings-only snapshots and are exported/restored only with explicit progress consent. Original music files are not copied.
- SQLite progress snapshots use `VACUUM INTO` when the device SQLite engine is version 3.27 or newer, then validate the resulting database with `PRAGMA integrity_check`.
- Snapshots are staged in a pending directory, receive a manifest only after payload writes, and are published only after completion. Each SAF file write is staged under a temporary sibling name, reopened and byte-for-byte verified, then swapped into place; when replacing an existing convenience export, the prior document is retained under a temporary recovery name until the new document is verified. Providers that cannot safely rename fail the write without first truncating the previous document. The writer also checks the persisted read/write URI grant before touching the destination and reports revoked SAF access separately so the app can direct the user to reselect the folder. Restore validates formats and schema before applying. The native SQLite restore gate also checks `PRAGMA integrity_check`, accepts only database `user_version` 1–10 (older versions are left for the normal migration path), and requires the core `songs`, `playlists`, `playlist_songs`, and `favorites` tables before the live database can be swapped. The upper bound is kept in sync with `DatabaseHelper._databaseVersion`.
- Restore captures the previous preferences, keeps a pre-restore database, journals its phase, and has startup recovery/rollback handling for process death during restore.
- A WorkManager periodic worker is configured for a seven-day cadence. It does not require network access and requests a battery-not-low constraint.
- Settings changes are debounced (30 seconds) and serialized through a write queue. A restore is serialized against backup writes.
- Change tracking now distinguishes portable settings from user-progress mutations. Settings changes trigger a settings snapshot; database analysis/history, DJ learned data, hot cues, transition memory and Intelligence learning/decision history trigger a progress snapshot only when the separate progress consent is enabled. This avoids repeatedly writing settings-only snapshots during playback or analysis when progress backup is disabled.
- The weekly Android worker writes its successful completion time into the same SharedPreferences key used by Dart's weekly-due check, preventing an immediate duplicate backup after a successful worker run.
- The weekly worker validates that the general-settings, equalizer, and Intelligence exports share one `exportedAt` generation before publishing. It now reopens and byte-verifies each copied configuration export and manifest after writing; the potentially large SQLite payload is checked with a streaming SHA-256 comparison to avoid loading the whole database into memory. The in-app Dart backup path also creates a consistent `VACUUM INTO` snapshot and streams that private snapshot through a narrowly scoped Android method that accepts only generated Resonate snapshot files; staged and published SAF documents are verified with streaming SHA-256 digests. If Dart refreshes those separate exports mid-copy, the worker rejects the mixed set and retries; the source generation is recorded in the manifest.
- Restore's mandatory pre-restore safety snapshot runs inside the already-held serialized queue. It must not enqueue and await the same queue from inside its own operation, which would deadlock.
- Up to 30 complete snapshots are retained by the current pruning logic.
- Backups exclude original audio files; analysis can reconnect when the original media is available again.

These are implementation facts, not proof of end-to-end reliability. Automated regression coverage now includes backup change routing, consent separation for learned data, settings/DJ/Intelligence persistence notifications, current playback-queue persistence notifications, queue and mix-memory notifications, playlist and DJ database mutations, and waveform retention changes. Settings-only restore coverage also verifies that destination URI grants, backup consent, and permission state from the current installation are not overwritten by another installation's backup. It also exercises both interrupted-restore journal outcomes: applying restores invoke native database rollback and restore the captured preferences, while committed restores finalize native cleanup without reverting the newly restored preferences. Both recovery paths require an explicit native success result; a failed or unconfirmed native operation preserves the journal for a later retry. The restore-queue deadlock was corrected by keeping the safety snapshot inside the existing serialized operation; physical restore-interruption testing remains outstanding. The SAF provider, scheduled-worker concurrency, interrupted restore and full reinstall/restore paths still require physical-device drills.

## Backup issues to resolve before calling it reliable

### P0 — Destination layout (implementation updated; device verification pending)

The selected SAF folder is now the backup root. New snapshots are written under its `Backups` child, with directly importable latest exports under `Settings`, `Equalizer`, and `Intelligence`; the app no longer creates an extra top-level `Resonate` directory. Restore lookup supports both the new direct-child layout and the previous `Resonate/Backups` layout, and backup history merges snapshots from both locations. Existing backups must remain discoverable after upgrading. Verify this migration on device with both a clean destination and a destination containing legacy snapshots.

### P0 — Verify every persisted data category

The code-level classification audit is in progress. The current preference policy exports ordinary portable configuration by default, while excluding the explicit progress-key set and keys classified as backup/consent, path/URI/folder, device, token/secret, permission, or diagnostics state. Library visibility (`library_restricted_song_ids`) is portable configuration and is retained. Regression coverage now asserts that representative portable settings survive export while the selected SAF destination, both backup-consent values, media-folder URI, permission timestamp, diagnostics token, and local backup path are excluded.

Progress consent owns the complete SQLite library snapshot and the separate learned-memory payload. The database schema currently contains `songs`, `playlists`, `playlist_songs`, `favorites`, `listening_events`, `song_dj_analysis`, `song_dj_profiles`, `dj_waveform_chunks`, and `dj_waveform_manifests`; progress restore must preserve the database as a whole, not just the four core library tables. The four core tables remain the minimum native restore compatibility gate, while SQLite integrity and database-version checks protect the full file.

Remaining audit gates are to inventory every active preference writer and confirm it is either portable, progress-only, or installation-specific; verify all progress mutations are routed to progress tracking; and run full settings-only/full-progress restore tests on a physical device. Restore must never overwrite the destination folder grant, backup consent, permission state, or device-specific paths with values from another installation.

### P0 — Restore correctness and crash safety

Exercise failure and process-death points before and after:
- staged database creation;
- database activation;
- preference application;
- restore journal commit;
- rollback-copy finalization.

Verify the journal and database recovery behavior for both settings-only and full-progress restores. Ensure the old database is never deleted until the restored state is committed and verified. Surface recovery failures clearly without silently discarding the only recoverable copy.

### P0 — Atomicity and partial writes

Validate document-provider behavior for replacement, duplicate names, interrupted streams, low storage, provider errors, and revoked URI grants. A manifest must only represent a fully written snapshot. A failed update must not corrupt the last known-good snapshot or the latest directly importable exports.

### P1 — Scheduling and change detection

Verify that:
- the weekly worker is unique and updated rather than duplicated;
- WorkManager reschedules after reboot according to platform behavior;
- force-stop, battery restrictions, Doze, and OEM background limits are handled honestly;
- a failed worker records a useful status and retries only when retryable;
- a missed weekly run is caught up on the next suitable app opportunity;
- rapid setting changes coalesce and a successful backup advances the correct timestamps;
- manual backup, settings-triggered backup, weekly backup, and pre-restore safety backup cannot race.

Do not promise an exact weekly execution time: WorkManager periodic work is inexact and Android may defer it.

### P1 — Backup discoverability and user feedback

Make backup status visible and understandable: last successful backup, destination availability, whether progress is included, SQLite capability limitations, and actionable errors when access is revoked or storage is unavailable. Distinguish “settings backed up” from “full progress backed up”; never label a settings-only snapshot as a complete recovery point.

### P1 — Restore compatibility

Maintain explicit schema versions and migration rules. Test restore from older supported backup versions and reject unknown future formats safely. A backup should remain usable across app upgrades and reinstallations.

### P1 — Retention and storage safety

Confirm pruning only removes complete, valid snapshots and never deletes the last known-good restore point. Test retention with mixed manual and scheduled backups and with providers that report incomplete metadata.

## Core playback reliability workstream

Previously observed device issues to keep in regression scope:

- Rapid repeated seeking/fast-forwarding can terminate Resonate unexpectedly.
- Swiping Resonate from Recents and reopening it during background playback has previously caused a fresh app launch while playback continued.
- Android may kill the process without a Dart crash; app diagnostics cannot reliably capture an OS-level kill. Use a manually triggered Android bug report when this occurs.
- Playback must remain owned by the Media3 playback service across UI recreation. Reopening the UI must reconnect to the existing playback session rather than create a second player or reset playback.
- Transport commands must remain serialized and explicit user intent must supersede stale automatic work.
- Crossfade, Autopilot, DJ mode, visualization, and Intelligence must not compromise the basic play/pause/seek/next/previous path.

Regression coverage should include repeated seek bursts, background playback, task removal, relaunch during playback, audio focus changes, headset/Bluetooth changes, queue transitions, and process recreation.

## Permission and platform reliability

- Resonate should work with only the required audio-library permission granted.
- Optional microphone/visualization, notification, and selected-folder permissions must fail gracefully.
- Re-check persisted SAF grants at use time and provide a reselect-folder path when revoked.
- Avoid introducing permissions merely to simplify implementation. Prefer existing user-granted folder access and scoped APIs.
- Verify behavior across Android 13, 14, 15, and 16, including permission denial and revocation.

## Release gates

A production release is not ready until all of the following are true:

1. CI is green for the exact release commit.
2. P0 backup/restore items are resolved and automated tests cover validation, partial failure, rollback, and schema compatibility.
3. A physical-device backup and restore drill succeeds, including reinstall/reselection of the destination folder and confirmation that progress resumes against the user's original music files.
4. Core playback regression tests pass, and the previously reported seek/task-removal scenarios have been exercised on device.
5. Final merged manifest, target API, AAB, signing, privacy policy, and Play declarations have been checked.
6. Signed upgrade installation over the previous app build succeeds without losing app identity or playback/library data.
7. Play pre-launch report issues are reviewed and resolved or explicitly accepted.

## Play submission checklist

- Configure protected CI secrets for `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`.
- Enrol in Play App Signing and retain a secure offline copy of the upload key.
- Update the About privacy-policy URL after merge to a stable URL and publish the same URL in Play Console.
- Complete Data safety, content rating, target audience, app access, foreground-service declarations, store listing, screenshots, and release notes based on the final app behavior.
- Review the final AAB and Play pre-launch report.
- Roll out gradually and monitor crashes, ANRs, playback failures, and user feedback.

## Working rule

Each engineering task should be scoped, implemented, tested, and checked by CI before moving to the next. A green CI run is necessary but does not replace physical-device testing. Do not claim a device scenario is fixed until it has been reproduced or exercised on a device.
