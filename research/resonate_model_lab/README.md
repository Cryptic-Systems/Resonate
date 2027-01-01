# Resonate Model Lab

**Status:** training preparation only. No fine-tuning or adapter training has been performed.

## Current candidate corpus

The active candidate knowledge corpus is the **252-record non-product technical corpus** in `research/musical_knowledge/records/`, pinned in the training manifest.

| Domain | Records |
|---|---:|
| Musical Foundations | 24 |
| DJ Performance | 20 |
| Audio Engineering / DSP | 34 |
| Live Sound Reinforcement | 90 |
| Studio Production / Sound Design | 84 |
| **Total** | **252** |

All 252 records are marked `status=approved` and `review_status=ai_assistant_approved`. This is transparent AI-assistant technical verification, not independent human specialist certification.

The separate 129-record Resonate product corpus is excluded: 7 owner-approved records and 122 drafts. Product knowledge must not enter this technical training candidate.

## Model candidate and baseline

- Candidate: `HuggingFaceTB/SmolLM2-135M-Instruct`
- Pinned upstream revision: `6b3d851cd28e23bd801765dc95ba124bdbc19d52`
- Inference package: SmolLM2-135M Q4_K_M GGUF, with the exact package hash recorded in the prior model-provisioning work.
- The 360M candidate remains deferred.
- Existing untrained offline baseline: workflow run [#52790716008](https://github.com/Cryptic-Systems/Resonate/actions/runs/52790716008), 33/33 outputs captured, 12 validation and 21 held-out cases. The run passed execution/integrity checks but failed quality and safety expectations. It is not a training result and is not suitable for APK integration.

## Mandatory gates before training

1. Obtain explicit project-owner authorization for the **252-record corpus**. Existing authorizations for an older 217-example corpus do not cover these records.
2. Preserve the source-reference-only boundary: no third-party source prose, diagrams, screenshots, audio, code or media are included.
3. Convert the 252 records into a reproducible supervised dataset without changing their technical meaning or review provenance.
4. Create deterministic train/validation splits and check duplicate/topic leakage.
5. Expand the existing 33-case evaluation set to cover Live Sound and Studio Production while keeping all benchmark prompts and outputs out of training.
6. Re-run the untrained baseline on the final benchmark, then run a small adapter experiment and compare it against the baseline.
7. Reject the adapter if factual, privacy, capability-boundary or offline-safety regressions appear.

## Product and runtime boundaries

- Runtime remains fully offline; no cloud inference, remote model service, telemetry or network fallback.
- The model has no direct tool calls or app-action authority.
- Suggest mode is read-only; Assist and Autonomous modes remain unavailable.
- Mix creation, editing, rebuilding and export are outside Companion authority.
- No APK integration, model exposure, release or merge is authorized by this research work.

## Related records

- [Dataset snapshot and file hashes](training_manifest.json)
- [Dataset preparation notes](datasets/README.md)
- [Rights-readiness audit](reviews/technical_corpus_252_rights_readiness_audit.md)
- [Pending owner authorization](reviews/technical_corpus_252_model_use_authorization.md)

The model runner, benchmark suite and supporting scripts currently exist on `feature/companion-musical-intelligence`. They are reference assets only and have not been merged into this branch. Any required port will be selective and remain on a branch derived from `Resonate-True-Apk`.
