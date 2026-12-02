# Google Play release checklist

This checklist records the Android-side safeguards in Resonate. It does not replace Play Console declarations, the Data safety form, a hosted privacy policy, or review of the final merged manifest and App Bundle.

## Build and signing

- The app explicitly targets Android 16 / API 36, the current Google Play submission target for new apps and updates as of 31 August 2026.
- CI currently builds release and debug APKs for device testing only. Google Play App Bundle (AAB) generation and inclusion in CI artifacts are intentionally disabled during the reliability-hardening phase; re-enable them during the dedicated release-preparation stage.
- Release builds are **not** signed with the Android debug key. CI artifacts are unsigned unless an upload keystore is supplied.
- For a signed build, provide these environment variables to Gradle:
  - `ANDROID_KEYSTORE_PATH`: path to the upload keystore file
  - `ANDROID_KEYSTORE_PASSWORD`
  - `ANDROID_KEY_ALIAS`
  - `ANDROID_KEY_PASSWORD`
- Enrol in Play App Signing and protect the upload keystore and credentials outside the repository. Never commit a keystore or passwords.
- Increment `versionCode` for every Play upload. Confirm the final package ID remains `com.Aetherion.Resonate`.

## Foreground service

- The only app-owned foreground service is Media3 playback, declared as `mediaPlayback` for the core user-initiated audio playback feature.
- Optional DJ analysis does **not** use a foreground service. Idle library scans and waveform chunks run in bounded batches while Resonate is foregrounded and playback is idle; they pause when the app backgrounds or music starts. Small deck-priority analysis may run during foreground playback. All DJ analysis pauses when the app backgrounds and resumes in later foreground opportunities.
- This avoids claiming `dataSync` or `specialUse` for optional analysis that Android can safely defer. Do not add a DJ-analysis foreground-service type unless the implementation and Play policy justification are redesigned and reviewed.
- In Play Console, declare only the foreground-service types actually present in the final merged manifest. For the current implementation, that is the Media3 `mediaPlayback` type.

## Permissions

- Core music-library access uses `READ_MEDIA_AUDIO` on Android 13+ and legacy `READ_EXTERNAL_STORAGE` only through API 32.
- `RECORD_AUDIO` is optional and is requested only after the user explicitly taps **Allow playback spectrum access** in Visualization & Orb settings. The screen explains that Android requires this permission for playback-spectrum capture and that Resonate does not record, save, or upload microphone audio.
- `POST_NOTIFICATIONS` is optional. Denial must not block playback or local library access.
- User-selected music and backup folders use Storage Access Framework URI grants; Resonate does not request all-files access.
- No exact-alarm permission, write-settings permission, image/video library permission, or `MANAGE_EXTERNAL_STORAGE` permission is declared.
- Keep permission prompts contextual. Never request microphone access merely because playback starts.

## Play Console declarations and pre-submission checks

1. Complete the App content declarations for the `mediaPlayback` foreground-service type only.
2. Complete the Data safety form from the final app behavior and merged manifest. Describe local audio access, optional playback-spectrum permission, diagnostic export, and user-selected backup destinations accurately. Do not claim collection or sharing is absent without checking the final dependency/manifest merge and any future SDK additions.
3. Publish a stable public privacy-policy URL and add it to the Play listing. The in-app About screen currently links to the policy file on the `resonate-voice-audit` branch; after merging, update that link to the permanent `main` branch URL or your hosted policy URL. Keep the in-app copy and Play listing URL identical. The policy must describe local media access, optional spectrum capture, local diagnostics, user-selected backup storage, and Android system backup behavior.
4. Verify the final merged manifest and AAB, not just the source manifest. Check for permissions contributed by transitive Android libraries.
5. Test on Android 13, 14, 15, and 16 devices or emulators: denied notifications, denied microphone, revoked media permission, background playback, foreground-only DJ analysis pause/resume, task removal, and SAF grant revocation.
6. Test upgrade installation over the previous production build. Do not change the application ID or signing identity for an existing Play listing.
7. Complete Play pre-launch report, content rating, target audience, app access, store listing, screenshots, and release notes.

## Reliability release gate

The intended public-release window is January to mid-February 2027, subject to readiness. Reliability takes precedence over the calendar. See [`RELIABILITY_AND_RECOVERY_PLAN.md`](RELIABILITY_AND_RECOVERY_PLAN.md) for the current backup/restore audit, playback regression scope, and release gates. A green CI run is necessary but does not replace physical-device backup/restore drills or playback lifecycle testing.

## Important limitations

A successful CI build does not mean Play has approved the app. The developer must complete the Play Console declarations, supply and protect the upload key, publish the privacy policy, and validate the release on real devices. Android/Play policy requirements can change; re-check the official requirements immediately before submission.
