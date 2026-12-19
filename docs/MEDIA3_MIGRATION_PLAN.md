# Resonate Media3 Playback Architecture

## Current status

Resonate's Android playback migration has completed the engine cutover: **Media3 is the sole playback authority** and the Flutter `just_audio` playback implementation has been retired.

This document describes the current architecture and the remaining validation obligations. It supersedes the original staged migration proposal, whose initial-state assumptions are no longer current.

## Playback ownership

- **Native Media3 service/session:** owns the physical ExoPlayer decks, playback lifecycle, queue execution, active-deck identity, standby preparation, transition validation, promotion and recovery.
- **Flutter MusicProvider:** owns product-facing playback state and commands, delegates physical playback to the injected Media3 session, and does not construct or retain a competing player.
- **Transitions and DJ handoff:** execute through Media3-backed session operations. There is no legacy Flutter A/B deck or legacy crossfade executor.
- **System transport:** Media3 session integration is the authoritative path for native playback and transport commands.
- **DSP and audio effects:** remain integrated with the native playback path. Route changes continue to update the DSP output-device context.

## Dependency boundary

- `just_audio` is removed from `pubspec.yaml`; no Dart imports or exports from `package:just_audio/` are permitted in `lib/` or `test/`.
- The legacy Flutter deck-pair and transport implementations have been deleted.
- `audio_session` is intentionally retained. It is still used by Android output-route discovery and Bluetooth device monitoring; it is not a playback engine and its retention does not reintroduce `just_audio`.
- Do not remove `audio_session` unless those route and device-monitoring responsibilities have first been migrated and covered by equivalent tests.

The CI migration guard enforces the absence of `just_audio` imports and its direct dependency declaration.

## Preserved behavior and constraints

- Preserve Resonate's ten sound identities and established sound character.
- Keep DSP controls connected to the actual native output path; do not let visualization, DSP analysis, DJ analysis or library scanning block playback commands.
- Keep Android output-route classification conservative. A generic Bluetooth device name must not be treated as proof of a car route; explicit car route types remain authoritative.
- Route identity and Psychic's effective output-device classification must continue to be propagated to the DSP engine.
- Avoid unrelated product features or changes to the DSP engine during playback cleanup.

## Validation still required

Green CI verifies the automated checks that ran; it is not a substitute for physical-device sign-off. Continue validating the playback parity matrix on supported Android devices, including the minimum supported API where practical:

- foreground/background playback and service recreation;
- notification, lock-screen, headset and Bluetooth transport controls;
- queue operations, repeat/shuffle, seek, pause/resume and recovery;
- repeated crossfades, manual skips during transitions and DJ handoff;
- audio focus, interruptions, route changes and output-device classification;
- DSP/effect continuity across deck promotion and route changes;
- memory, CPU and transition latency under comparable workloads.

Do not claim device validation unless it has actually been performed and recorded.
