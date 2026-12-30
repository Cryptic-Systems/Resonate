# Initial model selection — Resonate Musical Intelligence

Decision date: 30 December 2026.

## Product-owner decision

**SmolLM2-135M-Instruct Q4_K_M is the sole initial model candidate.** Resonate will focus its first release research and specialisation work on this model rather than running a 135M-versus-360M bake-off.

The 360M candidate is deferred, not rejected. Reopen that option only if real user feedback and documented evaluation show that the 135M model cannot meet important product requirements. Do not spend the initial model budget or engineering effort maintaining a parallel candidate path without evidence of need.

## Selected artifact

| Field | Pinned value |
|---|---|
| Upstream model | `HuggingFaceTB/SmolLM2-135M-Instruct` |
| Quantised repository | `lmstudio-community/SmolLM2-135M-Instruct-GGUF` |
| Immutable GGUF revision | `bc0c9750aafd6018c0bf14262d2e6a58017bf500` |
| File | `SmolLM2-135M-Instruct-Q4_K_M.gguf` |
| Quantisation | `Q4_K_M` |
| Publisher-reported size | 105 MB (not an exact-byte audit) |
| SHA-256 | `bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169` |
| Xet hash | `4f2c8afe65b92497643dbee5024827d8fd18d3688a92e8dcdb7822e548d72948` |
| Licence metadata | Apache-2.0 |
| Quantiser / runtime reference | bartowski / llama.cpp b3991, commit `fc83a9e58479e4dd70054daa7afe5184c1bbe545` |

The upstream reference weights are pinned at revision `6b3d851cd28e23bd801765dc95ba124bdbc19d52`, SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`. This is a reproducible reference, **not proof** that the third-party quantiser consumed that exact blob. Conversion provenance remains an open gate.

## Specialisation strategy

The aim is a compact, text-only musical assistant with Resonate-specific product knowledge. Work should be staged:

1. Establish and preserve an unmodified 135M baseline before adaptation.
2. Build rights-cleared, versioned musical instruction examples covering music theory, harmony, rhythm, DJ craft, transitions, audio engineering and practical teaching.
3. Build a separate Resonate product-knowledge corpus grounded in verified current source code and implementation documentation. Distinguish shipped behaviour from roadmap proposals.
4. Curate high-quality demonstrations for helpful explanations, clarification, uncertainty, abstention, privacy and hard product boundaries.
5. Split train, validation and held-out data before training. Never train on held-out evaluation cases.
6. Evaluate supervised fine-tuning and parameter-efficient adaptation as experiments; compare each adapted model against the untouched baseline.
7. Keep model weights, adapter, tokenizer, runtime and all required metadata within the complete-package ceiling of 300,000,000 bytes.
8. Review every dataset's rights, source, licence, provenance and personal-data status. Do not include private user conversations, library contents or listening histories.
9. Distillation and teacher-generated data remain unapproved and require a separate decision.

Training does not automatically make the base model smaller. LoRA/adapter work also does not shrink the base weights. Any claimed size reduction must be measured from the complete package.

## Non-negotiable product constraints

- All inference remains on-device and offline.
- No cloud inference, network model services, automatic downloads, network fallback, telemetry or remote teacher calls.
- No model tool calls, app actions or action proposals.
- Companion can explain app capabilities but must not create, generate, evolve, edit, rebuild or export mixes.
- Suggest mode is read-only initially; Assist and Autonomous remain unavailable.
- Psychic integration remains through the typed bridge only.
- No audio perception claims until a validated on-device audio-perception subsystem is separately approved.
- Deterministic Companion remains available; generative inference stays unavailable until the local runtime and model pass all gates.
- Model settings belong inside Intelligence settings.
- Hybrid ownership: Resonate owns its product-specific curation, rights-cleared datasets, benchmarks, evaluation, adaptation code/configuration and original adapter work. Inherited pretrained weights remain governed by the upstream licence.

## Deferred larger model

SmolLM2-360M-Instruct Q4_K_M remains recorded in `approved_candidate_lock.json` as a deferred option. Reconsider it only after user feedback and measured 135M limitations justify the additional size and device cost.

## Sources and integrity

See `approved_candidate_lock.json` for immutable revisions, hashes, source URLs and unresolved provenance. See `benchmark_protocol.md` for offline verification and evaluation gates. Publisher-reported file size is not a complete-package audit.
