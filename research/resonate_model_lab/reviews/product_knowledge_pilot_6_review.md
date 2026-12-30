# Resonate Product Knowledge Pilot 6 — Review Record

**Review date:** 2026-12-30  
**Corpus:** `research/resonate_model_lab/datasets/resonate_product_knowledge_pilot_6.jsonl`  
**Evidence revision:** `b08acc6d90b4f528aecf9916971373932644a937`  
**Corpus review commit:** `b01d47a74bc1d2349e908b37750255587936b5d6`

## Review method and limits

This was an AI-assisted internal source review. It is not an independent human product-owner review, legal opinion, licence clearance or approval for model training. The examples were drafted with AI assistance and checked against repository implementation evidence; the target text is newly worded, but that does not itself resolve permission to use source-derived facts in model training.

## Disposition

- 50/50 examples source-checked by AI assistance against the pinned repository revision; all 52 distinct referenced source-file paths exist in that commit.
- 40 train / 10 validation; no held-out rows.
- All 50 rows have `review_status=reviewed`.
- All 50 rows have `licence_review=approved` under the scoped project-owner authorization in [product_knowledge_model_use_authorization.md](product_knowledge_model_use_authorization.md).
- **Not technically promoted for training.** Rights authorization and AI-assisted source review do not establish independent specialist approval, model quality, training readiness, model integration approval or authority to execute app actions.

## Review coverage

| IDs | Area | Review disposition |
|---|---|---|
| RPK001 | App identity and local-first scope | Matched README and Flutter package metadata; described compatible local files and avoided cloud-service claims. |
| RPK002–RPK010 | Library, scanning, folders, search, filters, duplicates and queueing | Checked Library screen/provider and audio-file/duplicate services. Qualified folder restriction, Android permission dependency and possible-duplicate semantics. |
| RPK011–RPK015 | Playlist creation, editing, deletion and smart playlists | Checked playlist screen, provider and service. Confirmed playlist deletion removes playlist associations, not source audio files; smart playlists are locally refreshed. |
| RPK016–RPK022 | Playback, queue, resume, audio focus, crossfade, Bluetooth and sleep timer | Checked README, playback provider, queue/resume stores, audio automation, crossfade and Bluetooth settings. Kept Android/device/route qualifications and avoided universal interruption guarantees. |
| RPK023–RPK027 | DSP, EQ, calibration, permissions and live status | Checked DSP settings, EQ provider/model, effects bridge, calibration bridge and permission service. Calibration wording matches the UI's relative room/device correction disclosure and speaker-route limitation. |
| RPK028–RPK034 | DJ Mode, Workspace, Transition Studio, handoff, tempo and harmonic mixing | Checked DJ settings/provider, workspace, transition studio, planner and harmonic compatibility. Distinguished optional planning/transition features from guarantees. Companion mix creation and export remain explicitly excluded. |
| RPK035–RPK041 | Intelligence, autonomy, local learning and Companion | Checked Intelligence settings/provider/store, Companion model settings, context contract/assembler and read-only conversation service. Explicitly separated app Intelligence authority from model conversation; context categories default off and actions are rejected. |
| RPK042–RPK043 | Diagnostics and report handling | Checked Diagnostics UI and service. Reports remain local until user export; problem reporting opens an email app; no automatic upload is claimed. |
| RPK044–RPK046 | Android permissions, notifications and microphone-dependent features | Checked permission service, Library and DSP/visualization flows. Media access is core; microphone and notifications are separate optional capabilities and must not gate playback. |
| RPK047–RPK050 | Backup, encryption, progress consent and restore | Checked backup service, crypto implementation and settings UI. Kept local destination, AES-256-GCM, Keystore passphrase protection, separate progress consent and exact-passphrase requirements. Follow-up QA corrected RPK049 to state the Android SQLite capability gate for progress snapshots. |

## Corrections and qualifications made during review

- RPK037 now says Intelligence is described as local learning and that local listening-history/pattern stores exist; it no longer implies a broader proof about all possible external data flows.
- RPK041 now makes clear that context categories default off and that the assembler/disclosure contract is not itself persisted consent or an app permission.
- RPK047 now qualifies the local Documents destination as mediated by Android's Storage Access Framework and dependent on the document provider and folder access.

## Residual gates

1. Independent human product-specialist review remains unavailable; this report is an AI-assisted internal review and must not be represented as independent specialist certification.
2. Scoped project-owner rights authorization for the 50 examples is recorded separately; third-party materials and model weights remain governed by their own licences.
3. Re-check evidence if any referenced implementation changes from the pinned commit.
4. Run the repository validator and retain its output.
5. Keep benchmark cases separate; do not use this pilot as benchmark or held-out material.
6. Do not train until technical promotion, benchmark, model-artifact, offline-runner and other Model Lab gates are explicitly passed.

Automated CI success validates repository checks/builds; it does not replace this factual review or the remaining legal and product-owner gates.
