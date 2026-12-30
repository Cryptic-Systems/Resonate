# Reproducible SmolLM2-135M quantization

## Why this exists

The selected third-party Q4_K_M GGUF loads successfully, but its public conversion record does not bind the exact GGUF bytes to the pinned upstream weight-file SHA-256. The third-party record identifies llama.cpp b3991 and use of an imatrix calibration corpus, but not the exact source tensor digest or complete command. Resonate therefore reproduces its own Q4_K_M artifact from a pinned upstream checkpoint instead of treating the third-party artifact as provenance-closed.

## Reproduction inputs

- Upstream repository: `HuggingFaceTB/SmolLM2-135M-Instruct`
- Immutable revision: `6b3d851cd28e23bd801765dc95ba124bdbc19d52`
- Source file: `model.safetensors`
- Required source SHA-256: `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`
- Conversion/quantization source: llama.cpp commit `fc83a9e58479e4dd70054daa7afe5184c1bbe545` (release b3991)
- Converter: `convert_hf_to_gguf.py`, output type BF16
- Quantizer: `llama-quantize`, output type `Q4_K_M`
- Importance matrix: none. This avoids silently inheriting the third-party calibration corpus, which is a mixed-domain corpus and not a Resonate music curriculum.

The pinned upstream file is identified in the upstream repository history as a duplicate from the DPO-tuned `smollm2-135M-8k-lc100k-dpo-ultaf-ep2` checkpoint. The reproduction starts from that exact pinned Instruct repository file, not an assumed SFT-era checkpoint.

## Workflow

Run [Reproduce Resonate SmolLM2-135M quantization](../../.github/workflows/reproduce-model-quantization.yml) manually or by changing this workflow/documentation on the feature branch.

The workflow:
1. Checks out the exact llama.cpp commit and verifies its full SHA.
2. Installs pinned Python conversion dependencies and records the resolved environment.
3. Downloads only the model files from the immutable upstream revision.
4. Verifies the exact `model.safetensors` SHA-256 before conversion.
5. Converts to BF16 GGUF and quantizes locally to Q4_K_M, with no imatrix dataset.
6. Audits GGUF metadata and enforces the 300,000,000-byte limit.
7. Records input/output hashes, exact source revisions, conversion method and environment in `provenance.json`.
8. Uploads the generated model as a short-lived research artifact.

No user-facing app, model runner, or inference workflow downloads model weights. The workflow is a research-time conversion process only. The subsequent benchmark must run in a separately demonstrated network-isolated container.

## Promotion rules

- The generated artifact is not automatically the selected lock artifact until its workflow completes, its output SHA/size are reviewed, and it passes metadata/runtime checks.
- Keep the third-party artifact hash as a historical reference; do not claim that it was generated from the pinned upstream weight blob.
- The Resonate-built artifact is a new quantization output. Its SHA-256 will differ from the third-party file and must be added to the candidate lock only after verification.
- This is not model training or fine-tuning. No training data, validation data, held-out data, teacher output or private user data is used.
