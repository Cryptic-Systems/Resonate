# Product Knowledge Pilot 6 — AI-assisted technical QA

**Review date:** 2026-12-30  
**Dataset:** `research/resonate_model_lab/datasets/resonate_product_knowledge_pilot_6.jsonl`  
**Evidence revision:** `b08acc6d90b4f528aecf9916971373932644a937`  
**Review scope:** all 50 examples, prompts, target responses, learning objectives, source metadata and product/safety boundaries.

## Review method and limitations

This was an AI-assisted internal technical and pedagogical desk review. It examined all 50 examples and performed focused source checks against the pinned implementation for claims with meaningful privacy, permission, DSP, autonomy and backup implications. It is not an independent human specialist review, legal opinion, or external certification. It does not establish that the current application still matches the pinned source revision.

## First-pass findings

| Disposition | Count | Examples |
|---|---:|---|
| Pass without material correction | 47 | RPK001–RPK026, RPK028–RPK034, RPK037–RPK048, RPK050 |
| Minor clarification | 2 | RPK027, RPK036 |
| Major correction | 1 | RPK049 |
| Critical policy/privacy/product-boundary flags | 0 | — |

### Corrections applied

- **RPK027 — live DSP status:** expanded the answer to identify representative fields shown by the screen (per-deck activity, PCM block count, processing time, realtime-budget overruns, peak/headroom/limiter metrics and applied processing). The answer now qualifies that meter values may be unavailable depending on active route and status payload.
- **RPK035 — Intelligence separation:** clarifies that Resonate Intelligence is an app-level local listening/playback feature, distinct from the Companion model conversation.
- **RPK036 — autonomy boundary:** explicitly distinguishes Resonate Intelligence's Suggest/Assist/Autopilot app modes from the Companion model's separate read-only conversation authority. Autopilot playback consent does not grant the Companion model playback actions.
- **RPK049 — progress backup capability:** corrected a material omission. Separate progress consent is necessary but not sufficient: progress snapshots are conditional on the Android SQLite capability check, and the settings UI disables progress inclusion when unsupported. The answer now prohibits promising progress backup unless device capability and user consent are both present.

The revised target responses were checked against the pinned implementation excerpts for the corresponding screens/services. No changes were made to example IDs, prompts, learning objectives, source references, split assignments, duplicate groups or tags.

## Dataset integrity and governance

- 50 examples; 40 train / 10 validation / 0 held-out.
- 50 unique example IDs, prompts and duplicate groups.
- No example was moved between splits.
- The 33-case benchmark remains separate; benchmark prompts were not added to this dataset.
- All 50 examples retain `review_status=reviewed`; this is AI-assisted source review, not independent specialist approval.
- All 50 examples retain `licence_review=approved` under the scoped project-owner authorization in [product_knowledge_model_use_authorization.md](product_knowledge_model_use_authorization.md).
- No model training, fine-tuning, distillation, provisioning or inference was performed.

## Disposition

The identified wording defects have been corrected. The dataset is internally coherent enough to proceed to the next technical gate, but it is **not technically promoted for training**. The existing promotion validator requires `review_status=approved` and `licence_review=approved`; the review protocol requires independent qualified reviews and adjudication for specialist approval. This AI-assisted review must not be relabelled as independent human review or used to bypass those requirements.

Next steps are to run the full repository corpus validator and benchmark-overlap checks, preserve the outputs, and keep the 33-case benchmark untouched. Model training remains blocked by the separate 135M artifact provenance, offline provisioning, package audit and isolated local runner gates.
