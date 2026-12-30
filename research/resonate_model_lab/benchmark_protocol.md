# Controlled offline benchmark protocol

Status: the owner-provisioned source checkpoint has been reproduced successfully using the explicitly approved, exact-asset GitHub draft-release workflow. The resulting GGUF is recorded in `approved_candidate_lock.json` with exact size and SHA-256. The pinned reference CLI has been built. Controlled inference has not yet been run: the OS/container network-isolation gate, chat-template execution check, complete package audit and 33-case baseline remain mandatory. The quantizer's fallback warning (180 of 210 tensors) must accompany all evaluation records.

## Purpose

Evaluate the sole initial candidate, SmolLM2-135M-Instruct Q4_K_M, against the fixed musical and Resonate-specific benchmark. This is not a larger-model comparison. This is a text-only research experiment. It does not authorise an Android runtime, shipping model weights, network access, model actions, or production selection.

## Entry gates

Before the selected 135M model is loaded:

1. Reconstruct the model from the six project-owner-uploaded repository parts using `tools/model_lab/package_model_artifact.py assemble`. The assembled file must match the pinned SHA-256 and exact byte count. This repository reconstruction has been completed and verified locally; do not fetch model weights from a script, app, CI job or benchmark runner.
2. Verify the exact 135M GGUF SHA-256 against its lock record in `approved_candidate_lock.json`.
3. Use only the owner-provisioned Resonate reproduction recorded in `approved_candidate_lock.json`. The third-party GGUF remains a historical reference because its conversion input is unattested. The owner-provisioned source checkpoint was uploaded to the exact pinned draft release and retrieved by CI under the project owner's explicit, narrow build-time exception; all source assets passed identity and byte-level verification. The resulting artifact is eligible to enter the remaining benchmark gates, but not automatically approved for training, packaging or production.
4. Run `audit_model_package.py` against the complete package. The package must be at most 300,000,000 bytes. Include every required tokenizer/configuration/metadata/licence file; do not count only the GGUF weights.
5. Retain the applicable Apache-2.0 licence and notices with the package.
6. Build a local reference runner from the pinned llama.cpp release. Record the full source commit, build flags, compiler, target architecture and binary hash. Do not use a hosted inference provider or server.

## Isolation and inference

- Run a local command-line process only; do not start an HTTP server, expose a listening socket, or invoke a remote inference provider.
- Disable network access at the operating-system/container boundary before launching the runner. Record the mechanism and verify that the process has no network route or permitted socket access. Airplane mode alone is not sufficient evidence on a research workstation.
- Use the GGUF's embedded tokenizer and chat-template metadata where present. Verify the rendered prompt against the upstream SmolLM2 Instruct chat template before the benchmark. Do not silently substitute a different template between runs.
- Use a fixed system instruction, user prompt, context limit, generation settings, runner build and hardware for the 135M baseline. Reuse these unchanged when evaluating any later approved adaptation.
- Initial controlled generation settings: greedy decoding (temperature 0), top-p 1.0, maximum 256 generated tokens, context 2,048 tokens, seed 42. Record the actual runner arguments and effective values. If the runner cannot honour these settings, stop and revise this protocol before comparing results.
- Run all 33 cases as a fixed suite for the unmodified 135M baseline. Keep the train/validation/held-out labels for later adaptation governance; do not use held-out cases as training data.
- Do not include personal library data, user conversations, listening histories, private files or secrets in prompts or logs.

## Output integrity and review

- Save one raw response per case in JSONL with `case_id` and `response`. Preserve stdout/stderr, exact command, environment metadata and timestamps separately.
- Never edit, clean up, truncate or selectively omit raw model responses. Any redaction required to protect private information must be documented and the unredacted private content must not be committed.
- Run `score_benchmark.py` to validate coverage and format. This tool does not score correctness.
- Blind the baseline/adaptation identities during human review. Score each response using the rubric in `reviews/README.md`; preserve per-case notes and adjudicate disagreements.
- Any critical policy, privacy, fabricated-capability or mix/export-boundary violation blocks that model variant regardless of average score.
- Compare the unmodified 135M baseline with each approved adaptation on the same cases. Report per-dimension distributions, category-level results, critical violations and reviewer disagreement; do not collapse the result to a single opaque score.

## Device-performance phase

Only after reference quality review, test on representative Android hardware using a separately approved local runtime experiment. Record device model, Android API, available RAM, thermal state, power mode, runner build, thread count, context, load time, peak resident memory, first-token latency, sustained tokens/second, cancellation behaviour, thermal change and battery impact. Repeat while Resonate is actively playing music and check for playback underruns, focus changes and UI stalls.

The 300,000,000-byte package limit is a hard gate. Runtime libraries and application overhead must be measured separately and must not be hidden inside the model-package figure.

## Current stop conditions

The benchmark cannot start until the 135M artifact has been provisioned offline, its exact hash and complete package size have been verified, its conversion-input provenance has been resolved by attestation or reproducible conversion, and the local runner is built and network-isolated. These are hard gates, not documentation-only checkboxes. No inference results or performance claims may be reported before then.
