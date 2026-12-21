# DJ SFX asset catalogue

Resonate ships a versioned, content-addressed sound-effect catalogue generated from the three source packs in 'tools/source_archives/dj_sfx/'.

## Current inventory

- 270 validated WAV source files.
- 203 unique assets after SHA-256 exact-content deduplication.
- 133 DJ transition/performance effects.
- 56 interface sounds.
- 14 branding/logo stings.
- All imported assets are uncompressed PCM24, 48 kHz, mono or stereo.
- Original 7z packs remain in the repository for provenance and reproducible imports; they are outside Flutter's declared asset roots and are not bundled into the APK.

The six retired generic samples ('airhorn.wav', 'gunshot.wav', 'impact.wav', 'rewind.wav', 'vinyl_scratch.wav', and 'whoosh.wav') are no longer shipped. The rack's remaining sample-backed 'whoosh', 'impact', and 'rewind' presets resolve to canonical assets from the new pack.

## Catalogue contract

- Manifest: 'assets/sfx/catalog.json'.
- Audio files: 'assets/sfx/catalog/<category>/<stable-id>.wav'.
- Stable ID: '<category>-<normalized-source-name>-<first-10-hex-of-SHA256>'.
- 'usage' is one of 'dj', 'ui', or 'branding'.
- Only 'usage: dj' assets are generated into the Dart and Android transition allowlists. Interface sounds and logo stings cannot be selected as mix transition cues.
- The Dart model validates schema version, ID/category/path agreement, unique IDs/paths/content hashes, sample format, sample rate, channel count, duration, and file-size bounds.

The generated registries are:
- 'lib/data/dj_sfx_asset_paths.g.dart'
- 'android/app/src/main/kotlin/com/Aetherion/Resonate/export/OfflineMixSfxCatalog.kt'

Do not edit those generated files manually. Regenerate them from the manifest and source archives.

## Supported render contract

- Native offline decoding accepts PCM16 and PCM24 WAV, normalizes to stereo PCM16 at the render sample rate, and rejects malformed, compressed, oversized, or overlong assets.
- Bundled one-shot read/decode limit: 8 MiB per asset.
- Maximum 4 SFX cues per transition and 32 cues per mix.
- Cue output frames must fall inside the transition window.
- Cue gain is bounded to '0 < gain <= 0.12'.
- Fade-in and fade-out durations must be non-negative and their combined length cannot exceed the approved asset duration.
- Unknown IDs, mismatched paths, and unavailable bundled files are rejected or reported; missing files use the renderer's safe transition fallback.
- Exact duplicate audio is retained only once in the shipped catalogue.

## Automatic DJ selection

Automatic DJ's SFX personality is stored independently of the existing transition-aggressiveness setting. It biases catalogue selection and frequency; the existing aggressiveness setting continues to govern the procedural preset path. The SFX personality defaults to **Balanced** and supports **Explore**, **Party**, **Calm**, and **Surprise**. Selection is probabilistic and context-aware; it does not force an effect on every transition. It biases candidates by energy, transition kind, recent asset usage, and (for Explore/Surprise) category variety. Confident verse, pre-chorus, chorus, and bridge section labels reduce the chance of an effect. This is section-aware restraint, not direct vocal-activity detection; the current analysis model does not expose a vocal-presence signal.

Only catalogue assets with `usage: dj` can be selected automatically. Playback uses the existing Media3 auxiliary-effects session; no secondary Flutter audio player is created. Asset length, exact byte count, and SHA-256 are checked before playback.

## Manual mix cues

The Mix Editor's transition SFX browser exposes canonical catalogue categories and assets, with individual asset audition while the main track is paused. Manual cues persist a stable asset ID, transition-relative offset, gain, fade-in, and fade-out.

- Older projects without fade fields load with both fades set to zero.
- Fade values are bounded by the approved asset duration.
- Manual audition applies the same linear fade envelope as offline export (the audition volume updates at a short platform-timer interval; offline export applies the envelope per PCM frame).
- Offline render plans carry fade durations in milliseconds; native rendering converts them to sample frames and applies the envelope across output blocks without restarting it at block boundaries.

## Asset integrity

The generated Android allowlist records each DJ asset's path, SHA-256, exact byte length, and conservative duration bound. Live automatic playback, manual audition, and offline export verify the exact asset bytes before use. A mismatched or unavailable asset is not decoded or played.

## Rebuilding the catalogue

On a Linux environment with '7z', 'ffmpeg', and 'ffprobe' installed:

1. Run 'python3 tools/audit_dj_sfx_archives.py' to validate and inventory the source packs.
2. Run 'python3 tools/import_dj_sfx_assets.py' to rebuild the deduplicated WAV catalogue, manifest, and generated allowlists.

The importer is deterministic and safe to rerun. It accepts the retained archive location and does not move source archives again if they are already under 'tools/source_archives/dj_sfx/'.

## Rights and attribution

The source packs did not include machine-readable licensing or attribution metadata in the audited inventory. The catalogue preserves source archive and member-path provenance, but rights/attribution should be confirmed before distributing the effects outside the project.
