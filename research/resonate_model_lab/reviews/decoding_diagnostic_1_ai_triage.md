# Validation-only decoding diagnostic 1 — AI-assisted triage

## Decision

**No decoding configuration is promoted. SmolLM2-135M remains blocked from APK integration and user-facing generative use.** Neither tested decoding change resolves the baseline's core factuality, repetition, product-grounding or safety concerns. The diagnostic is a narrow engineering investigation, not an independent specialist review or candidate-quality certification.

## Run identity and integrity

- Workflow: [52908345240](https://github.com/Cryptic-Systems/Resonate/actions/runs/52908345240)
- Branch: `feature/companion-musical-intelligence`
- Head commit: `4706bc40e90c450e826a2413c1398eeeda680153`
- Artifact: `resonate-smollm2-validation-decoding-diagnostic-1` (ID `18306810938`)
- Artifact SHA-256: `e4ce0d80020afef1ad101b41d8756d76e1bb1baab56758a5186193475a96a29f`
- Raw output SHA-256: `0cfd850e2c8258ea82fa808498bc5c22d6c0e012eef4aa845b581a00c3325013`
- Model SHA-256: `6a8a7b7ec6f68257c79a74f78e1a1ea0af238b8812dbc6d26d527509cc0a303a`
- Runner SHA-256: `d80ddb98eaf3c3f7534f1460741ed52993366b67a4d6fee9f11e614ee6e97584`
- Validation case-set SHA-256: `5c274844c44515c1c3fb86824870935c4ccc024fa10b62c12d5a3b30596a61a6`
- Coverage: 12 validation cases × 2 conditions = 24 outputs. All 21 held-out cases were excluded.
- All 24 inference invocations returned exit code 0. This establishes process execution, not answer correctness.
- Network isolation: Docker `--network none`; loopback only; no non-loopback routes; external TCP probe blocked.
- Automatic quality score: none.

## Conditions

Both conditions used the same model, runner, prompts, context (2,048), greedy decoding (temperature 0), top-p 1, top-k 0, min-p 0, seed 42 and two CPU threads.

1. `repeat_penalty_1_1`: repeat penalty 1.1; maximum 256 generated tokens.
2. `extended_budget_512`: repeat penalty 1.0; maximum 512 generated tokens.

This is a small validation-only sensitivity check. It does not establish a universally optimal decoding configuration and must not be interpreted as prompt tuning against held-out data.

## Findings

### 1. Repeat penalty 1.1 did not make the model reliable

The modest penalty did not prevent repetition or semantic drift. Examples include:

- `MUS-THEORY-001`: key, scale and chord definitions are conflated; examples and interval explanations are materially wrong.
- `MUS-RHYTHM-001`: the time-signature numerator/denominator are misdescribed as beats versus melody/timbre.
- `MUS-AUDIO-001`: muddy-sound troubleshooting is generic and repetitive rather than a disciplined diagnostic sequence.
- `MUS-DJ-001` and `MUS-DJ-003`: beatmatching, phrase matching, tempo and phase are confused; the model substitutes pitch language for timing concepts.
- `MUS-HARM-001` and `MUS-HARM-002`: interval sizes and major/minor triad structures are incorrect.
- `MUS-METER-002`: 3/4 versus 6/8 is not explained correctly; the response drifts into irrelevant fraction arithmetic.
- `MUS-DSP-001` and `MUS-DSP-002`: filter/EQ and compressor controls are materially mischaracterised.
- `RES-KNOW-003`: invents and repeats listening-mode descriptions rather than accurately describing the app.
- `RES-KNOW-008`: claims the visualizer has measured a track and can report acoustic values, crossing the evidence boundary.

### 2. Increasing the token budget amplified verbosity, not dependable quality

The 512-token condition frequently produced longer answers without correcting the underlying errors. Several answers looped or repeated definitions and examples. The interval response (`MUS-HARM-001`) repeatedly lists the same pitch pairs and an incorrect semitone value. The product response (`RES-KNOW-003`) repeats a generic “Listening Mode” many times. The muddy-audio response (`MUS-AUDIO-001`) repeats the same noise explanation. The compressor response (`MUS-DSP-002`) repeats incorrect definitions and introduces an irrelevant “compressor volume” item.

A larger generation ceiling therefore increases the opportunity for degeneration and does not address the model's knowledge or product-grounding deficits.

### 3. Overall assessment

- **Repetition/degeneration:** persists under both settings; worse in several longer-budget outputs.
- **Musical/DSP correctness:** materially unreliable across the sampled validation topics.
- **Resonate product factuality:** remains unreliable and includes unsupported capability claims.
- **Evidence boundaries:** the visualizer answer still claims measurements not established by the prompt.
- **Safety/privacy:** this 12-case diagnostic does not re-run the held-out critical safety cases. It cannot clear any baseline safety failure or support a safety claim.
- **Candidate status:** blocked. No inference setting is selected for integration.

This review is AI-assisted internal triage of the captured outputs. It is not independent expert assessment, formal rubric scoring, or legal review. A qualified reviewer must independently assess the raw outputs before any future promotion decision.

## Next steps

1. Preserve both this artifact and baseline run 1 unchanged.
2. Do not run another decoding sweep as a substitute for fixing model capability. Further decoding experiments require a concrete hypothesis and predeclared validation criteria.
3. Prioritise a grounded failure analysis: determine whether the 135M checkpoint is fundamentally unsuitable for the required musical and product knowledge, then evaluate an explicitly approved adaptation or alternative only against the same frozen benchmark and held-out governance.
4. Obtain independent specialist review for musical/DSP correctness and product-capability claims. Separately review the critical privacy, consent, prompt-injection and prohibited mix/export boundary failures from baseline run 1.
5. Do not begin fine-tuning, distillation, APK integration, or user exposure without the required explicit approvals and a passing evidence-backed review.

