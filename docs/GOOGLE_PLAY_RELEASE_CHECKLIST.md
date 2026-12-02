# Google Play release checklist

This checklist records the Android-side safeguards in Resonate. It does not replace Play Console declarations, the Data safety form, a hosted privacy policy, or review of the final merged manifest and App Bundle.

## Build and signing

- The app explicitly targets Android 16 / API 36, the current Google Play submission target for new apps and updates as of 31 August 2026.
- CI builds both a release APK for device testing and a release Android App Bundle (AAB) for Play distribution.
- Release builds are **not** signed with the Android debug key. CI artifacts are unsigned unless an upload keystore is supplied.
- For a signed build, provide these environment variables to Gradle:
  - `ANDROID_KEYSTORE_PATH`: path to the upload keystore file
  - `ANDROID_KEYSTORE_PASSWORD`
  - `ANDROID_KEY_ALIAS`
  - `ANDROID_KEY_PASSWORD`
- Enrol in Play App Signing and protect the upload keystore and credentials outside the repository. Never commit a keystore or passwords.
- Increment `versionCode` for every Play upload. Confirm the final package ID remains `com.Aetherion.Resonate`.

## Foreground service

- The DJ library analysis service uses `dataSync`, not `specialUse`: Android explicitly includes local file processing in the data-sync use cases.
- The service is non-exported, started by Resonate's own analysis flow, displays an ongoing notification, and uses `START_NOT_STICKY`.
- Android 15+ imposes a six-hour total daily runtime limit on data-sync foreground services. The native service implements the timeout callback and releases its foreground state.
- In Play Console, declare the `dataSync` foreground-service use case and accurately describe it as user-visible, local DJ-library file analysis. Explain why the task is user-initiated or user-perceptible, why it cannot be deferred during an active analysis session, and how users can stop analysis in the app. Do not claim that the declaration guarantees approval.
- Re-check the foreground-service declaration against the current Play Console form and policy before submission.

## Permissions

- Core music-library access uses `READ_MEDIA_AUDIO` on Android 13+ and legacy `READ_EXTERNAL_STORAGE` only through API 32.
- `RECORD_AUDIO` is optional and is requested only after the user explicitly taps **Allow playback spectrum access** in Visualization & Orb settings. The screen explains that Android requires this permission for playback-spectrum capture and that Resonate does not record, save, or upload microphone audio.
- `POST_NOTIFICATIONS` is optional. Denial must not block playback or local library access.
- User-selected music and backup folders use Storage Access Framework URI grants; Resonate does not request all-files access.
- No exact-alarm permission, write-settings permission, image/video library permission, or `MANAGE_EXTERNAL_STORAGE` permission is declared.
- Keep permission prompts contextual. Never request microphone access merely because playback starts.

## Play Console declarations and pre-submission checks

1. Complete the App content declarations, including the `dataSync` foreground-service type.
2. Complete the Data safety form from the final app behavior and merged manifest. Describe local audio access, optional playback-spectrum permission, diagnostic export, and user-selected backup destinations accurately. Do not claim collection or sharing is absent without checking the final dependency/manifest merge and any future SDK additions.
3. Publish a public privacy-policy URL and add it to the Play listing. Ensure the in-app About/Privacy entry points to the same policy. The policy must describe local media access, optional spectrum capture, local diagnostics, user-selected backup storage, and Android system backup behavior.
4. Verify the final merged manifest and AAB, not just the source manifest. Check for permissions contributed by transitive Android libraries.
5. Test on Android 13, 14, 15, and 16 devices or emulators: denied notifications, denied microphone, revoked media permission, background playback, long-running DJ analysis, task removal, and SAF grant revocation.
6. Test upgrade installation over the previous production build. Do not change the application ID or signing identity for an existing Play listing.
7. Complete Play pre-launch report, content rating, target audience, app access, store listing, screenshots, and release notes.

## Important limitations

A successful CI build does not mean Play has approved the app. The developer must complete the Play Console declarations, supply and protect the upload key, publish the privacy policy, and validate the release on real devices. Android/Play policy requirements can change; re-check the official requirements immediately before submission.
