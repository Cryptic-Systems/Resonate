# Owner-provisioned SmolLM2-135M source snapshot

This directory is the only accepted input location for a reproducible conversion of the pinned SmolLM2-135M Instruct source checkpoint.

**The app and benchmark runner must never download model weights.** For the controlled reproduction workflow only, the project owner has approved CI retrieval of the exact assets from GitHub draft release `504012764` (`resonate-smollm2-source-2026-12-30`). The workflow pins the release ID, each asset ID, filename, size and SHA-256, checks that the release remains a draft, then independently verifies downloaded bytes. It has no Hugging Face or arbitrary-URL fallback. This is a narrow build-time provisioning exception; it does not permit runtime model downloads or network inference.

## Required upstream input

- Repository: `HuggingFaceTB/SmolLM2-135M-Instruct`
- Revision: `6b3d851cd28e23bd801765dc95ba124bdbc19d52`
- `model.safetensors`: 269,060,552 bytes
- Required SHA-256: `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`

Also provide these files from the same immutable revision:
`config.json`, `tokenizer.json`, `tokenizer_config.json`, `special_tokens_map.json`, `vocab.json`, and `merges.txt`. `generation_config.json` is optional.

## Owner-provisioned draft release

The source snapshot is provisioned in the owner-controlled draft release:

- Release ID: `504012764`
- Tag: `resonate-smollm2-source-2026-12-30`
- Weight asset ID: `972190376`
- Weight filename: `model.safetensors`
- Expected weight size: `269060552` bytes
- Expected weight SHA-256: `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`

The release also contains the required configuration/tokenizer assets. Keep the release as a draft. Do not upload a partial `.part` file, rename an incomplete download, or replace assets without updating the pinned identity and checksums through review.

## Conversion workflow

The workflow `.github/workflows/reproduce-model-quantization.yml` is triggered by approved source-artifact/workflow changes or manually. It checks that the exact owner-controlled draft release is still a draft and that all eight required assets match their pinned IDs, names, sizes and GitHub API digests. It retrieves only those exact release assets, independently verifies each downloaded file with SHA-256, generates a source snapshot manifest, converts locally to BF16 GGUF and quantizes to Q4_K_M without an external imatrix corpus. It has no Hugging Face fallback. This narrowly scoped build-time CI retrieval was explicitly approved by the project owner; the app and inference runner must never download model weights or use network inference.

The owner-provisioned reproduction completed in workflow run 52787223313 and is recorded in `research/resonate_model_lab/approved_candidate_lock.json`. Its exact source bytes were verified against the pinned upstream SHA-256 before conversion. It may proceed to the separate offline-inference and quality gates; it is not yet approved for APK packaging or production. The quantizer reported fallback quantization for 180 of 210 tensors, which must remain visible in evaluation records.
