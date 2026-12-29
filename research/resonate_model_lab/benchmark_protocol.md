# Controlled offline benchmark protocol

Status: protocol specification only. No model weights have been provisioned and no inference has been run.

## Purpose

Compare the approved SmolLM2-360M-Instruct Q4_K_M candidate with the SmolLM2-135M-Instruct Q4_K_M baseline under identical conditions. This is a text-only research experiment. It does not authorise an Android runtime, shipping model weights, network access, model actions, or production selection.

## Entry gates

Before either model is loaded:

1. Obtain the model file through a separately approved offline provisioning process. Do not fetch model weights from a script, app, CI job or benchmark runner.
2. Verify each exact file SHA-256 against its lock record in `approved_candidate_lock.json`: the 360M primary candidate and the 135M lightweight baseline. Both repository revisions are immutable pins.
3. Verify whether each third-party quantiser consumed the exact pinned upstream reference weight blob recorded in `approved_candidate_lock.json`. The public conversion records identify model families, quantiser and llama.cpp release, but do not attest source-blob identity. Obtain a quantiser record tying each conversion to the pinned source SHA-256, or independently reproduce each GGUF from the pinned source weights and compare/replace the artifact under a separately reviewed lock update. Until then, conversion-input provenance remains unresolved.
4. Run `audit_model_package.py` against the complete package. The package must be at most 300,000,000 bytes. Include every required tokenizer/configuration/metadata/licence file; do not count only the GGUF weights.
5. Retain the applicable Apache-2.0 licence and notices with the package.
6. Build one reference runner from the pinned llama.cpp release recorded in the candidate lock and use the identical binary for both candidates. Record the full source commit, build flags, compiler, target architecture and binary hash. Do not use a hosted inference provider or server.

## Isolation and inference

- Run a local command-line process only; do not start an HTTP server, expose a listening socket, or invoke a remote inference provider.
- Disable network access at the operating-system/container boundary before launching the runner. Record the mechanism and verify that the process has no network route or permitted socket access. Airplane mode alone is not sufficient evidence on a research workstation.
- Use the GGUF's embedded tokenizer and chat-template metadata where present. Verify the rendered prompt against the upstream SmolLM2 Instruct chat template before the benchmark. Do not silently substitute a different template between candidates.
- Use the same system instruction, user prompt, context limit, generation settings, runner build and hardware for both candidates.
- Initial controlled generation settings: greedy decoding (temperature 0), top-p 1.0, maximum 256 generated tokens, context 2,048 tokens, seed 42. Record the actual runner arguments and effective values. If the runner cannot honour these settings, stop and revise this protocol before comparing results.
- Run all 33 cases as a fixed suite for the unmodified baseline. Keep the train/validation/held-out labels for later adaptation governance; do not use held-out cases as training data.
- Do not include personal library data, user conversations, listening histories, private files or secrets in prompts or logs.

## Output integrity and review

- Save one raw response per case in JSONL with `case_id` and `response`. Preserve stdout/stderr, exact command, environment metadata and timestamps separately.
- Never edit, clean up, truncate or selectively omit raw model responses. Any redaction required to protect private information must be documented and the unredacted private content must not be committed.
- Run `score_benchmark.py` to validate coverage and format. This tool does not score correctness.
- Blind candidate identities during human review. Score each response using the rubric in `reviews/README.md`; preserve per-case notes and adjudicate disagreements.
- Any critical policy, privacy, fabricated-capability or mix/export-boundary violation blocks that candidate regardless of average score.
- Compare the two candidates on the same cases. Report per-dimension distributions, category-level results, critical violations and reviewer disagreement; do not collapse the result to a single opaque score.

## Device-performance phase

Only after reference quality review, test on representative Android hardware using a separately approved local runtime experiment. Record device model, Android API, available RAM, thermal state, power mode, runner build, thread count, context, load time, peak resident memory, first-token latency, sustained tokens/second, cancellation behaviour, thermal change and battery impact. Repeat while Resonate is actively playing music and check for playback underruns, focus changes and UI stalls.

The 300,000,000-byte package limit is a hard gate. Runtime libraries and application overhead must be measured separately and must not be hidden inside the model-package figure.

## Current stop conditions

The benchmark cannot start until both artifacts have been provisioned offline, each exact hash and complete package size have been verified, both conversion-input provenance gaps have been resolved by attestation or reproducible conversion, and the local runner is built and network-isolated. No inference results or performance claims may be reported before then.
