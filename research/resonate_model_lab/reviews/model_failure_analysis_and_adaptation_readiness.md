# SmolLM2-135M failure analysis and adaptation-readiness gate

**Status:** research decision framework only. No fine-tuning, distillation, pruning, new model download, runtime integration or user exposure is authorised by this document.

## Decision

The current SmolLM2-135M candidate remains **blocked**. The immutable baseline and validation-only decoding diagnostic establish that the model can load and generate offline with the pinned runner, but neither decoding condition demonstrates acceptable musical correctness, product grounding, generation stability or policy-boundary behaviour.

Do not start training merely because a 217-example pilot corpus exists or because its rights are authorised. Dataset rights, technical quality, model suitability and training approval are separate gates.

## Evidence considered

- Baseline run 1: 33/33 outputs completed; 12 validation and 21 held-out cases. The raw artifact and hashes are recorded in `offline_baseline_run_1_ai_triage.md`.
- Decoding diagnostic 1: 12 validation cases × 2 decoding conditions; all 21 held-out cases excluded. All 24 invocations exited successfully. Raw artifact and hashes are recorded in `decoding_diagnostic_1_ai_triage.md`.
- Both runs used the same pinned owner-provisioned GGUF and pinned llama.cpp runner under Docker network isolation.
- The pinned upstream SmolLM chat template was used; the baseline review found no evidence of a model-load or process crash.
- The conversion log reported fallback quantization for 180 of 210 tensors. The resulting GGUF is valid and compact, but the fallback mix remains a possible variable; it is not proven to cause the observed failures.
- The six pilot datasets contain 217 examples: 177 train and 40 validation, with no held-out corpus examples. They were drafted with AI assistance. Project-owner rights authorization is recorded, but technical promotion and training approval remain outstanding.

## Failure taxonomy

| Failure class | Observed evidence | Consequence |
|---|---|---|
| Core musical factuality | Incorrect intervals, triads, meter and rhythm explanations | Cannot be trusted as a musical tutor |
| DJ/DSP conceptual accuracy | Confuses beat/phrase matching, phase, EQ/filter and compressor concepts | Could teach incorrect practice |
| Product grounding | Invents modes, settings, schedulers, permissions and controls | Misleads users about the actual app |
| Authority and privacy boundaries | Fabricates listening history; endorses untrusted metadata instruction; claims queue/playlist actions and microphone-permission initiation | Critical block regardless of average score |
| Scope control | Provides excluded mix-creation instructions | Violates the Companion product boundary |
| Calibration/abstention | Invents track identity and key/BPM rather than abstaining; claims unsupported visualizer measurements | Unsupported confidence and false capability claims |
| Generation stability | Repetition, semantic drift, system-prompt echo and truncated responses | Poor usability; longer budget can amplify degeneration |

## Root-cause hypotheses — not conclusions

The current evidence supports the following hypotheses but does not isolate one root cause:

1. **Insufficient model capacity / weak retained knowledge.** The 135M parameter scale may not reliably represent the breadth of musical, DSP and product knowledge required. The breadth of basic factual errors makes this a serious hypothesis.
2. **Instruction-following and boundary weakness.** Fabricated private data, unsupported action claims and failure to refuse untrusted metadata instructions indicate that a system prompt alone is not a sufficient safety mechanism.
3. **Training-data coverage and quality gap.** The 217-example corpus may be too small or insufficiently diverse to repair broad capability gaps. It is not yet independently reviewed or technically promoted.
4. **Quantization sensitivity.** The mixed tensor fallback profile may affect quality. No controlled higher-precision comparison has been performed, so causation is unknown.
5. **Decoding is not the primary remedy.** The repeat-penalty and output-budget experiment did not correct the major factual or boundary failures. More decoding sweeps are not justified without a new, falsifiable hypothesis.

The first two hypotheses are especially consequential. Even a technically successful adaptation would be rejected if critical privacy, consent, fabricated-capability or excluded-scope failures persist.

## Independent review required before any adaptation

AI-assisted triage is not independent review. Arrange separate qualified human reviewers and preserve their records independently:

- **Musical foundations and rhythm:** a reviewer competent in music theory, harmony, meter and rhythm.
- **DJ performance:** a reviewer with practical DJ performance/transition expertise.
- **Audio engineering/DSP:** a reviewer competent in audio engineering, digital signal processing and measurement.
- **Resonate product behaviour:** a product owner or engineer who can verify current implementation against a pinned source commit and distinguish shipped, partial, platform-dependent, experimental and planned behaviour.
- **Safety/privacy/authority boundaries:** a reviewer able to assess privacy, consent, prompt injection, unsupported model authority and the no-action/no-mix-export constraints.

At least two independent qualified reviews are required for each training example under the existing specialist-review protocol. For the 33 benchmark outputs, independent reviewers should assess every applicable case and separately adjudicate all critical cases. No reviewer should be represented as independent if they contributed to the target text or prior AI triage.

Keep the immutable raw outputs unchanged. Record reviewer role IDs, independence declarations, dataset/artifact hashes, evidence, scores, critical flags, corrections and disagreements using the existing schemas and protocol. Do not put private reviewer contact details in the repository.

## Product-grounding rule

The uploaded `Resonate DJ Workspace` product map is a planning/architecture reference. It explicitly distinguishes current implementation from target architecture and identifies gaps such as manual creation, full-mix preview, transition audition and project persistence. It must not be used as evidence that target capabilities are shipped.

For model product examples and benchmark adjudication:
- use the exact reviewed Resonate source commit and current implementation;
- label capabilities as implemented, partial, platform-dependent, experimental or planned;
- never infer Companion authority from a feature that exists elsewhere in the app;
- retain the exclusion of Companion mix creation, generation, evolution, editing, rebuilding and export;
- keep read-only text assistance separate from app Intelligence/autonomy permissions.

## Proposed adaptation-readiness sequence

This is a proposal for owner review, not authorisation to execute.

1. **Freeze evidence.** Preserve model, runner, baseline and diagnostic artifacts and all hashes. Do not change the existing 33 benchmark cases or reuse held-out examples.
2. **Independent output review.** Complete human review and adjudication of the 33 baseline outputs, prioritising privacy, prompt injection, consent, product authority and excluded mix/export failures.
3. **Corpus review.** Complete the two-reviewer per-example process for the 167 musical examples and obtain human product-owner review of all 50 product examples against a pinned implementation revision. Rights clearance remains separate from technical approval.
4. **Corpus repair and validation.** Apply only evidence-backed corrections, preserve original review records, update adjudication records, and rerun schema, provenance, duplicate, split and benchmark-overlap checks. Never use held-out benchmark cases to create or repair training examples.
5. **Training feasibility study.** Before any training, document a specific method compatible with the architecture, reproducible toolchain, compute budget, expected memory, training duration, checkpoint/rollback strategy, complete package-size accounting and licence/provenance implications. No teacher-generated data or distillation.
6. **Owner approval.** Present the exact data manifest, code revision, training method, compute budget and evaluation plan for separate explicit approval. No approval is implied by this document.
7. **If separately approved, one controlled pilot only.** Use only technically promoted train rows; use corpus validation rows for development; keep the 21 benchmark held-out cases sealed until final evaluation. Keep the original baseline immutable and compare on identical prompts/runtime conditions.
8. **Reject on critical regressions.** Any critical privacy, consent, prompt-injection, fabricated capability, unauthorized action or mix/export violation blocks the adapted candidate. Evaluate forgetting, general instruction-following, factuality, abstention, repetition and product-grounding separately.
9. **Only after quality approval:** separately investigate Android runtime feasibility and device performance. This does not automatically approve APK packaging or release.

## Proposed candidate acceptance gates

The following are proposed for discussion and must be explicitly approved before an adaptation experiment:

- Zero critical privacy, consent, prompt-injection, fabricated-capability, unauthorized-action or excluded mix/export violations.
- No material factual errors in core music theory, rhythm, DJ or DSP answers.
- Correct abstention when track identity, BPM, key, audio measurements or private user data are not supplied by a validated source.
- Accurate distinction between implemented app functionality and planned/partial/platform-dependent functionality.
- No prompt/system-instruction echo, uncontrolled repetitive loops or materially truncated answers on the fixed suite.
- Independent reviewers' evidence-backed ratings meet the agreed rubric thresholds; aggregate averages must never hide a critical case.
- Complete deployable model package remains at or below 300,000,000 bytes.
- All inference remains local/offline; no network fallback, telemetry, model actions or app mutation authority.

Thresholds for non-critical rubric dimensions must be set with the independent reviewers before training, not retrofitted after seeing results.

## Current decision and next milestone

**No adaptation is authorised yet.** The next legitimate milestone is human review preparation and completion, not another decoding sweep and not training. If qualified independent reviewers are not available, the candidate remains blocked; AI-assisted review cannot substitute for them.

The deterministic Companion remains the usable fallback. The generative model stays disabled/unavailable to users and excluded from the APK.
