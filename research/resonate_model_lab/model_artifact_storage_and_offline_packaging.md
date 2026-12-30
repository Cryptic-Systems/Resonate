# Model artifact storage and offline APK packaging

## Product requirement

The selected model must ship inside Resonate. A user must not need to download model weights separately, sign in to a model provider, or connect to the internet to use Companion inference. The app must load the model from local packaged storage. This document describes repository/build-time handling only; it does not claim that an Android inference runtime is integrated.

## Pinned artifact

- Repository: `lmstudio-community/SmolLM2-135M-Instruct-GGUF`
- Immutable revision: `bc0c9750aafd6018c0bf14262d2e6a58017bf500`
- File: `SmolLM2-135M-Instruct-Q4_K_M.gguf`
- Verified exact size: **105,454,144 bytes**
- Verified SHA-256: `bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169`
- Published Xet hash: `4f2c8afe65b92497643dbee5024827d8fd18d3688a92e8dcdb7822e548d72948`
- Upstream quantizer: bartowski; reported llama.cpp release b3991
- Model licence metadata: Apache 2.0; the third-party GGUF conversion and its provenance remain distinct from the upstream model.

The project-owner-uploaded artifact has been reassembled from the six repository parts. Every part's byte count and SHA-256 matched the committed manifest. The resulting GGUF is exactly 105,454,144 bytes and its SHA-256 matches the pinned publisher hash above. This verifies byte integrity of the repository upload; it does not establish conversion-input provenance or validate runtime/tokenizer behaviour.

An independent, read-only GGUF header/metadata audit was run against the reconstructed file. It parsed GGUF v3, 272 tensors, 33 metadata entries, architecture `llama`, context length 8,192, a 49,152-token vocabulary, tokenizer model `gpt2`, pre-tokenizer `smollm`, and a 368-character embedded chat template containing the expected SmolLM message delimiters. The audit does not load tensor data, execute the tokenizer, validate the template in llama.cpp, or perform inference. The reusable checker is `tools/model_lab/audit_gguf_metadata.py`.

The public conversion record has now been located in bartowski's `SmolLM2-135M-Instruct-GGUF` model card. It identifies the original Hugging Face model, llama.cpp release b3991, and use of the imatrix option with a linked calibration dataset. The LM Studio Community copy also identifies bartowski as quantizer and b3991 as the conversion release. This improves process provenance, but neither public record ties this exact GGUF byte stream to the pinned upstream `model.safetensors` SHA-256 or records the complete conversion command/configuration. Conversion-input identity therefore remains unresolved; do not describe the GGUF as independently reproducible. The owner-provisioned reproduction in workflow run 52787223313 retrieved the exact source assets from project-owner draft release 504012764 under the explicitly approved build-time CI exception, verified all asset identities and bytes, and reproduced a 105,453,920-byte GGUF with SHA-256 `6a8a7b7ec6f68257c79a74f78e1a1ea0af238b8812dbc6d26d527509cc0a303a`. It is eligible to proceed to offline inference gates, but not yet to APK packaging or production. The quantizer reported fallback quantization for 180 of 210 tensors. See [the reproducible quantization record](reproducible_quantization.md). See the [bartowski conversion record](https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/blob/main/README.md) and [LM Studio Community model record](https://huggingface.co/lmstudio-community/SmolLM2-135M-Instruct-GGUF/blob/main/README.md).



### Upstream checkpoint lineage clarification

The pinned upstream Instruct repository revision is `6b3d851cd28e23bd801765dc95ba124bdbc19d52`; its `model.safetensors` has SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`. Repository history identifies that file as copied from the DPO-tuned `smollm2-135M-8k-lc100k-dpo-ultaf-ep2` checkpoint. The upstream model card describes supervised fine-tuning followed by DPO using UltraFeedback.

The GGUF metadata's `general.name` and `general.finetune` strings retain an SFT-era identifier (`Smollm2 135M 8k Lc100K Mix1 Ep2`). This label is not, by itself, proof that the converter used the wrong checkpoint: metadata labels can be inherited from conversion inputs and do not cryptographically identify the source tensor file. The pinned DPO-derived Instruct weights are a plausible source for this conversion, but the public quantizer record still does not bind the exact GGUF bytes to the pinned source SHA-256 or publish the full conversion command/configuration. Therefore the provenance gap remains open; neither the metadata label nor the plausible lineage closes it.

## Repository storage: lossless chunks

The exact model exceeds GitHub's regular Git single-file limit, so the project-owner supplied six lossless chunks of at most 20 MiB under `research/resonate_model_lab/model_artifact/parts/`. The adjacent `manifest.json` records each part's exact byte count and SHA-256 plus the complete artifact size and SHA-256.

The current repository upload manifest uses `format: lossless_fixed_size_chunks`, `original_size_bytes`, `original_sha256`, and per-part `file` fields. The packaging helper now supports both this upload format and its original `format_version: 1` format. Assembly rejects unsafe or duplicate filenames, missing files, size/hash mismatches, total-size mismatches and whole-artifact hash mismatches. It writes to a temporary file and only publishes the output after all checks pass.

Reconstruct and verify locally:

```bash
python3 tools/model_lab/package_model_artifact.py assemble \
  --input-dir research/resonate_model_lab/model_artifact/parts \
  --output /tmp/SmolLM2-135M-Instruct-Q4_K_M.gguf \
  --expected-sha256 bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169
```

No model download is performed by this command. Do not commit a placeholder, a Git LFS pointer in place of model bytes, or an unverified file.

## Build and user experience

A future local/offline build step may assemble the GGUF from checked-in parts, verify the exact hash and size, and package it as a local app asset alongside the required runtime libraries and licence notices. Android runtime integration is not yet present. The model must remain disabled in the app until the local runtime, quality and device-performance gates are passed.

The APK's compressed size, installed footprint, ABI-specific native runtime size, peak RAM and startup latency must be measured separately. The 300,000,000-byte ceiling applies to the complete installed model package, not just GGUF weights. The app and benchmark runner must never fetch model weights. A narrow owner-approved exception permits the controlled reproduction workflow to retrieve only the exact pinned assets from draft GitHub release `504012764`; release identity, draft status, asset IDs, names, sizes, API digests and downloaded byte-level SHA-256 values are checked. No Hugging Face fallback or arbitrary URL is permitted.

## Current status

- Six repository chunks and their manifest are present and individually verified.
- Repository-side assembly has been exercised against the owner-uploaded manifest; the reconstructed file matches the pinned exact byte count and SHA-256.
- The helper and tests support both the original helper manifest and the repository upload manifest.
- Conversion-input provenance remains unresolved for the third-party GGUF. The first CI-generated Resonate quantization is quarantined because it downloaded model weights in CI.
- The next reproduction uses the exact owner-provisioned assets in draft GitHub release `504012764`; CI retrieves only those pinned assets and verifies their downloaded bytes. This is a build-time exception and does not authorize app/runtime downloads or network inference.
- The read-only GGUF header/metadata audit passes. Pinned llama.cpp build, tokenizer execution/chat-template validation, OS-level network isolation and the untouched 33-case baseline have not yet been completed.
- No fine-tuning, Android runtime integration or production inference has occurred.
- The project owner has authorized all 217 curriculum examples for Resonate model work; technical promotion gates remain separate.

This is repository artifact preparation, not permission to enable model inference or introduce network model access.


## Owner-provisioned source checkpoint reproduction

The owner-approved source checkpoint is stored in draft GitHub release ID `504012764`, tag `resonate-smollm2-source-2026-12-30`. The controlled workflow pins the release ID and eight asset IDs (the weights plus seven configuration/tokenizer files), verifies the release remains a draft, checks each asset's exact filename, byte count and GitHub SHA-256 metadata, downloads only those asset IDs, and independently verifies the bytes with `sha256sum`. It generates a reproducible source manifest before conversion. There is no Hugging Face fallback and no user-facing download. The exception is restricted to the build-time conversion workflow; Resonate itself remains offline and must bundle its final quantized artifact before user testing.
