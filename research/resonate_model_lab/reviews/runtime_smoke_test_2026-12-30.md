# Exploratory runtime smoke test — 30 December 2026

Status: **runtime load passed; quality warning observed; not a benchmark**.

## Inputs

- Runner source: llama.cpp commit `fc83a9e58479e4dd70054daa7afe5184c1bbe545`.
- Runner binary SHA-256: `d80ddb98eaf3c3f7534f1460741ed52993366b67a4d6fee9f11e614ee6e97584`.
- Model file: third-party `SmolLM2-135M-Instruct-Q4_K_M.gguf`.
- Model bytes: `105454144`.
- Model SHA-256: `bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169`.

## Observations

- The CLI loaded GGUF v3 metadata and all 272 tensors.
- The embedded tokenizer loaded as a 49,152-token BPE vocabulary with 48,900 merges.
- The embedded chat template was present and the llama.cpp conversation path accepted the model's message format.
- One exploratory music-theory prompt asked for the definition of a perfect authentic cadence. The generated answer described a vague sense of balance/harmony and omitted the defining V–I harmonic motion and root-position/soprano-tonic conditions. It was therefore materially incorrect.
- A piped interactive conversation attempt did not terminate cleanly and produced additional unintended turns. Do not use that interactive invocation for benchmark capture.

## Limitations

- This was one exploratory prompt only, not the fixed 33-case baseline.
- The inference process was not run inside a verified OS/container network boundary. The platform environment had no outbound network available, but this does not satisfy the protocol's explicit isolation evidence.
- The third-party GGUF's conversion input identity remains unverified.
- No raw benchmark JSONL was produced; this response must not be counted as a benchmark result.
- No training or fine-tuning was performed.

## Decision

Do not promote the third-party GGUF for benchmark or production use. Reproduce Q4_K_M from the pinned upstream weights using the documented Resonate workflow, then run the controlled baseline inside a container with `--network none` and preserve all raw outputs. Treat this sample as an early quality warning, not a final assessment of the candidate.
