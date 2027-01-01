# Dataset preparation

## Current source corpus

The current candidate is the 252-record technical knowledge corpus under:

`research/musical_knowledge/records/`

It contains 45 JSONL pilot files across five non-product domains:

- Musical Foundations — 24 records
- DJ Performance — 20 records
- Audio Engineering / DSP — 34 records
- Live Sound Reinforcement — 90 records
- Studio Production / Sound Design — 84 records

Every included record is marked `status=approved` and `review_status=ai_assistant_approved`. This review class means AI-assistant technical verification; it is not independent human specialist review.

## Exclusions

- Do not include the 129 Resonate product-knowledge records in this dataset. Seven are owner-approved and 122 remain drafts.
- Do not include the legacy 217-example dataset on `feature/companion-musical-intelligence`; it is a separate historical candidate with its own authorizations and review state.
- Do not include benchmark prompts, benchmark expected answers or model outputs in training.
- Do not include third-party source text, manuals, article passages, diagrams, screenshots, code, audio or other media.

## Transformation policy

No supervised examples have been generated from the 252 records yet. After owner authorization, the proposed first experiment is one example per approved record. A deterministic converter should preserve:

- the record ID and domain;
- the canonical explanation;
- key points, examples, common misconceptions and limitations;
- source IDs and source locators as provenance metadata; and
- the original AI-assistant review class.

The converter must not silently rewrite technical content, upgrade review status, or mark rights as approved. Train/validation assignment must be deterministic and must keep duplicate groups together. Benchmark cases remain a separate evaluation-only set.

## Current gate

**Training eligibility: blocked pending explicit owner authorization for these 252 records.** See `../reviews/technical_corpus_252_model_use_authorization.md`.
