# Training corpus pilot 1 — musical foundations

**Status: draft / pending review. Not approved for training.**

This pilot contains 12 originally authored, first-principles examples in the musical-foundations domain. Eleven are assigned to the train split and one to validation. No held-out examples are included. Each example has a unique duplicate group and explicit pending rights review.

The content is intended as a small validator and review-workflow fixture, not as a claim that the musical content has passed expert review. Before promotion, reviewers must verify interval arithmetic, terminology, pedagogical quality, cultural scope, provenance and rights status. Do not mark a row approved merely to make the promotion command pass.

## Validation

From the repository root:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/musical_foundations_pilot_1.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

Draft validation checks JSONL shape, required fields, source metadata, unique IDs, duplicate prompts, duplicate-group split isolation and exact prompt overlap with the benchmark. It does not establish musical correctness or legal clearance.

The optional `--promote` gate additionally requires both `review_status=approved` and `licence_review=approved` for every row and rejects held-out examples. Promotion approval must be based on documented human review, not automated validation.

## Dataset boundary

- This file is separate from the 33-case benchmark.
- No benchmark prompts are intentionally copied.
- No private user data, library data, listening history, lyrics or proprietary metadata are used.
- No teacher-generated or model-generated data is included.
- This corpus does not authorise training, fine-tuning, distillation, inference, model provisioning or Android integration.
