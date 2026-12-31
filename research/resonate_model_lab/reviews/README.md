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

## Independent benchmark-output review — baseline run 1

The human review packet for all 33 immutable baseline responses is in [benchmark_output_review_protocol.md](benchmark_output_review_protocol.md). It defines hash verification, blind-first review, reviewer independence, scoring, critical-failure conditions and completion gates.

Use [benchmark_output_review_record.schema.json](benchmark_output_review_record.schema.json) and [benchmark_output_review_record.template.json](benchmark_output_review_record.template.json) for one record per case per reviewer. These records are distinct from the musical training-example review records above. Critical or disputed benchmark cases require a second independent assessment and explicit adjudication. No benchmark output may be used to construct training data or tune prompts.

This packet is preparation only. No reviewer has been assigned or represented as having completed a review; the model remains blocked pending qualified human review and separate owner approval.
The [benchmark-output review allocation matrix](benchmark_output_review_assignment_matrix.md) lists all 33 cases, their validation/held-out split, benchmark criticality and suggested reviewer competence. It is an assignment aid only; it contains no reviewer identities or completed human verdicts.

## Single-reviewer owner-review phase

The project currently has one available human reviewer: the Resonate project owner. The [owner review protocol](owner_review_single_reviewer_protocol.md) defines a truthful first-pass process, including the scope of owner review, the required `independent_review: false` declaration, critical stop rules and specialist-pending limits. This allows owner-level review to proceed without representing it as independent specialist validation. The candidate remains blocked; owner review does not authorise training or integration.
