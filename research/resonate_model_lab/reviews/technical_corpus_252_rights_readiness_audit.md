# Technical Knowledge Corpus — provenance and rights-readiness audit

**Audit date:** 2027-01-01  
**Corpus branch:** `research/musical-knowledge-foundation`  
**Pinned corpus commit:** `4a5534257005a1c8968bf306de3cf238dbdf9089`  
**Corpus size:** 252 records across 45 JSONL files

## Executive finding

The 252 records are AI-assisted original explanations and examples. Their source entries are references used for fact-checking. The records do not bundle third-party source prose, diagrams, screenshots, audio, source code or other media.

The source register states that publishers and standards bodies retain their respective rights and that their materials are references only. Some references identify open licences (including CC BY-SA, GFDL and the UK Open Government Licence v3.0); many vendor manuals, standards and publisher articles remain under their publishers' own terms. Exact licence and reuse conditions vary by source.

**Disposition: technical approval complete; project-owner model-use authorization for these 252 records is pending. No training examples have been generated and no training has been performed.**

## Corpus inventory

| Domain | Files | Records | Technical status |
|---|---:|---:|---|
| Musical Foundations | 5 | 24 | AI-assistant approved |
| DJ Performance | 5 | 20 | AI-assistant approved |
| Audio Engineering / DSP | 6 | 34 | AI-assistant approved |
| Live Sound Reinforcement | 15 | 90 | AI-assistant approved |
| Studio Production / Sound Design | 14 | 84 | AI-assistant approved |
| **Total** | **45** | **252** | **AI-assistant approved** |

The separate product corpus contains 129 records (7 owner-approved and 122 drafts) and is excluded from this candidate.

## Authorship and review provenance

- The technical records were drafted with AI assistance as original explanations, examples, key points, misconceptions and limitations.
- All 252 records have `status=approved`, `provenance.authoring_method=ai_assistant_verified` and `review.review_status=ai_assistant_approved`.
- The review metadata identifies an AI-assistant technical verifier with `independent=false`.
- This is not independent human specialist review, external certification or a legal opinion.
- Technical approval and rights authorization are separate gates.

## Third-party source treatment

- The source register records publishers' rights and treats external material as references only.
- No source prose, diagrams, screenshots, manuals, article text, code, audio or media are bundled in the 252 records.
- Some source references are open-licensed; others are copyrighted vendor documentation, standards, educational material or publisher articles. The applicable licence must be checked before any source text or media is copied, adapted or redistributed.
- The 252-record candidate consists of the original Resonate knowledge records, not the referenced source documents.

### Explicit training restriction found and action taken

Two Rational Acoustics article references used in an earlier draft of Live Sound Pilot 5 contained an explicit prohibition on use of their material for generative-AI training:

- `RATIONAL-SMAART-MEASUREMENT101`
- `RATIONAL-STIPA`

Those source IDs and record references were removed. Transfer-function/coherence claims were rechecked against FLUX and REW documentation; STIPA claims were rechecked against NTi Audio guidance. The source register now records the removal. The Rational Acoustics material is not part of this corpus candidate.

This was a targeted check, not an exhaustive legal review of every publisher's current terms.

## Prior authorization does not cover this corpus

The model lab on `feature/companion-musical-intelligence` contains separate owner-authorization records for an older 217-example corpus. Those authorizations are scoped to those 217 examples and do **not** automatically extend to the new 252 technical records.

The 252 records therefore remain `pending_owner_authorization` for supervised training, fine-tuning, adapter training, evaluation use beyond ordinary repository review, quantization and integrated distribution.

## Required owner decision

The project owner must explicitly authorize or decline the use described in `technical_corpus_252_model_use_authorization.md`.

Any authorization:
- applies only to these 252 original Resonate records and the specified Resonate model use;
- does not grant rights in third-party source documents, standards, software, datasets, assets or model weights;
- does not authorize copying source prose/media into Resonate assets;
- does not authorize cloud inference, network model services, unrelated products or external model distribution; and
- is not an external legal opinion or a substitute for specialist legal advice where required.

## Current disposition

| Gate | Status |
|---|---|
| Technical record validation | Passed in repository CI |
| Non-product corpus count and uniqueness | 252 records; 252 unique IDs |
| Technical review metadata | 252 AI-assistant approved |
| Product records excluded | Confirmed |
| Explicit no-AI source restriction found | Removed and replaced |
| Third-party source text/media bundled | No |
| Full legal review of every publisher term | Not performed |
| Owner authorization for 252-record training use | **Pending** |
| Training examples generated | No |
| Fine-tuning performed | No |
| APK integration or release | Not authorized |

