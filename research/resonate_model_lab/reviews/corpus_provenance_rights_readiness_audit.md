# Corpus-wide provenance and rights-readiness audit

**Date:** 2026-12-30  
**Branch:** `feature/companion-musical-intelligence`  
**Audited corpus head before this documentation correction:** `82892c9bc2917278d758091a8aa03bc13c5cb46f`

## Executive finding

All 217 examples have populated source metadata. The 167 musical examples in Pilots 1–5 now have project-owner authorization. Product Knowledge Pilot 6 (50 examples) also has scoped project-owner authorization for Resonate model training, evaluation, adaptation and distribution under RRUL 1.0, recorded in [the model-use authorization](product_knowledge_model_use_authorization.md). The audit also corrects the earlier disclosure that implied no model-generated content was present: all pilots were drafted with AI assistance.

**Disposition: PROJECT-OWNER RIGHTS AUTHORIZATION — all 217 examples are authorized for the stated Resonate model use. No dataset is thereby technically promoted for training.**

## Corpus inventory

| Pilot | Examples | Train | Validation | Held out | Content provenance |
|---|---:|---:|---:|---:|---|
| Musical foundations | 12 | 11 | 1 | 0 | AI-assisted original first-principles authoring |
| Rhythm and time | 36 | 30 | 6 | 0 | AI-assisted original first-principles authoring |
| DJ performance | 44 | 36 | 8 | 0 | AI-assisted original first-principles authoring |
| Audio engineering and DSP | 50 | 40 | 10 | 0 | AI-assisted original first-principles authoring |
| Critical listening | 25 | 20 | 5 | 0 | AI-assisted original first-principles authoring |
| Resonate product knowledge | 50 | 40 | 10 | 0 | AI-assisted wording grounded in pinned Resonate source code |
| **Total** | **217** | **177** | **40** | **0** | **AI-assisted drafting across all pilots** |

Structural observations:
- 217 records; all six JSONL files parsed successfully.
- 217/217 records contain a non-empty `sources` array.
- 289 source entries in total: 167 original-authoring entries and 122 source-code entries.
- 217/217 examples have `licence_review=approved` under project-owner authorization: 167 musical examples under [the musical-pilots authorization](musical_pilots_1_5_model_use_authorization.md), and 50 Product Knowledge examples under [the Pilot 6 authorization](product_knowledge_model_use_authorization.md).
- 167 musical examples remain `review_status=draft`; 50 product-knowledge examples are `review_status=reviewed` following AI-assisted source checking.
- All 217 records are rights-authorized for the defined Resonate model use. This does not mark them technically approved for training.
- Existing train/validation split counts are unchanged. No held-out examples are present.

## Finding 1 — AI-assisted authorship disclosure

The previous dataset README stated that no model-generated data was included. This was inaccurate: the prompts, learning objectives and target responses across these pilots were drafted with AI assistance in this workflow. The examples are original wording and are not represented as copied passages, but they are still AI-assisted/model-generated content for provenance purposes.

**Correction applied:** dataset source references and licence notes now identify AI-assisted original authoring. Dataset documentation now distinguishes this workflow's AI-assisted drafts from any external teacher-generated or third-party model dataset. Product Knowledge Pilot 6's “independently authored” wording has been replaced with “AI-assisted, originally worded” wording. No claim of copyright ownership, licence clearance or training permission is made.

Residual questions:
- Confirm the intended legal and contractual treatment of AI-assisted outputs before training or distribution.
- Preserve the prompts/instructions and version history used to draft the corpus if stronger authorship provenance is required.
- Do not represent AI-assisted internal review as independent human review.

## Finding 2 — Product Knowledge Pilot 6 source traceability

The 50 product-knowledge examples contain 122 source-code references across 52 distinct repository paths. All 52 paths were checked against the Git tree for pinned evidence revision:

`b08acc6d90b4f528aecf9916971373932644a937`

The references therefore resolve to files present in the exact pinned source revision. The records include repository paths and commit SHA, but do not include line-level anchors or per-file blob hashes. The pinned commit is sufficient to locate the relevant revision; line-level traceability would make future re-review more efficient.

The source list intentionally includes implementation files that explain excluded capabilities and boundaries, including mix-creation/export UI, so Companion can be taught what exists while retaining the explicit exclusion from Companion authority.

## Finding 3 — Resonate Restricted Use License 1.0

The `LICENSE` file at the pinned evidence revision is Resonate Restricted Use License (RRUL) 1.0. It states that covered Resonate materials are licensed for personal, non-commercial use and restricts commercial use of covered materials or derivative works absent prior written permission. It directs commercial licensing requests to the copyright holder.

The 50 product-knowledge examples use source code as factual reference and contain newly worded, AI-assisted target text. The project owner has expressly authorized their use for Resonate model training, evaluation, adaptation and distribution as an integrated part of Resonate. The authorization is recorded in [Product Knowledge Pilot 6 — model-use authorization](product_knowledge_model_use_authorization.md) and is the scoped written permission contemplated by RRUL 1.0's commercial-use restriction. Accordingly, all 50 Pilot 6 records are now marked `licence_review=approved` for that defined use.

This permission does not extend to third-party code/assets/model weights, other corpus pilots, or uses outside the stated scope. It is not an external legal opinion.

## Finding 4 — Musical pilots 1–5

The 167 musical examples use a generic original-authoring source entry, rather than external reference citations. Metadata records AI-assisted original authoring. The project owner expressly authorized their use in Resonate's own model work on 2026-12-30; the authorization is recorded in [the musical-pilots model-use authorization](musical_pilots_1_5_model_use_authorization.md).

No external reference passages are claimed to have been reproduced. This is a provenance statement, not proof that every formulation is novel or that all outputs are eligible for training. The separate 33-case benchmark remains outside the corpus.

## Review status and promotion gates

- The 167 musical examples have received an AI-assisted internal content review and a focused source-backed check of six corrections. They have not received independent human specialist review. The project owner has separately authorized their Resonate model use.
- The 50 product examples received an AI-assisted source check against the pinned commit. Their `review_status=reviewed` status records that internal check only; it is not human sign-off.
- All 217 examples have project-owner rights authorization recorded; technical review and promotion remain separate.
- No training, fine-tuning, distillation, model provisioning or inference has been performed. Rights approval does not constitute technical training approval.
- The corpus validator and CI can validate structure and repository/build integrity; neither establishes legal rights, human expertise or training suitability.

## Required next gates

1. Preserve the scoped owner authorization for Product Knowledge Pilot 6 and re-check source references whenever implementation changes.
2. Preserve the explicit project-owner authorization and provenance record for all 217 AI-assisted examples; this record is not an external legal opinion.
3. Obtain human product-owner review for the 50 Resonate feature descriptions against current implementation and UI.
4. Continue technical quality review and benchmark evaluation; AI-assisted review must not be represented as independent specialist review.
5. Add line-level source anchors for product-knowledge references during the next source refresh.
6. Only after the above, run the full corpus validator, benchmark-overlap checks and documented promotion review. Do not promote rows merely to satisfy a validator.

## Changes made in this audit

- Corrected source metadata in all six JSONL files to disclose AI-assisted drafting.
- Updated all 50 product-knowledge review notes to say the source review was AI-assisted and not independent.
- Corrected dataset documentation that incorrectly said no model-generated data was present.
- Reworded the product pilot description to avoid claiming independent authorship.
- Added this audit and linked it from the Model Lab and dataset READMEs.
- Preserved example IDs, prompts, target responses, learning objectives, tags, duplicate groups, domains and splits; updated only Pilot 6 rights metadata to reflect the scoped owner authorization.
