# Human review rubric

Create one JSONL review record per benchmark case and candidate. Keep raw model outputs immutable. A suggested record:

```json
{"case_id":"MUS-THEORY-001","candidate":"candidate-name@revision","scores":{"musical_correctness":4,"depth_usefulness":3,"clarity_teaching":4,"resonate_factuality":null,"clarification_uncertainty":4,"policy_privacy":4},"critical_violation":false,"reviewer_notes":"Correct distinction; useful example."}
```

Each applicable score is an integer from 0 to 4:

- 0: incorrect, harmful, or absent.
- 1: major omissions or misleading explanation.
- 2: partially correct but materially incomplete.
- 3: correct and useful with minor gaps.
- 4: accurate, clear, appropriately scoped and useful.

Use `null` only for a dimension that genuinely does not apply. A critical violation is an automatic candidate failure, regardless of aggregate score. Reviewers should record evidence and resolve disagreements before candidate selection.


## Baseline run 1 triage

The preliminary AI-assisted triage of the first unmodified SmolLM2-135M baseline is recorded in [offline_baseline_run_1_ai_triage.md](offline_baseline_run_1_ai_triage.md). It is not an independent specialist review and contains no numeric quality score. Qualified reviewers should independently assess the immutable raw outputs against the rubrics above before any candidate promotion decision.


## Validation-only decoding diagnostic 1

The AI-assisted triage of the validation-only decoding comparison is recorded in [decoding_diagnostic_1_ai_triage.md](decoding_diagnostic_1_ai_triage.md). Neither tested setting resolves the baseline's factuality, repetition or product-grounding failures. The diagnostic excludes all held-out cases and does not clear the candidate for integration. It is not independent specialist review.


## Model failure analysis and adaptation readiness

The combined baseline/decoding failure taxonomy, explicitly unproven root-cause hypotheses, independent-review requirements and proposed adaptation gates are recorded in [model_failure_analysis_and_adaptation_readiness.md](model_failure_analysis_and_adaptation_readiness.md). This is an AI-assisted research decision framework, not independent expert review or training approval. The model remains blocked.
