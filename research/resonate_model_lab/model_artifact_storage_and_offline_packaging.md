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

The project-owner-uploaded archive was safely extracted. The GGUF's exact SHA-256 matches the pinned publisher hash. Local metadata inspection found GGUF version 3, 272 tensors, 33 metadata entries, a 49,152-token tokenizer vocabulary, tokenizer model `gpt2`, pre-tokenizer `smollm`, and an embedded chat template. This confirms that the expected tokenizer and chat-template metadata are present; it does not replace validation with the pinned llama.cpp runtime.

The artifact's hash and metadata are verified, but conversion provenance is not closed: the publisher's conversion has not yet been independently reproduced or attested as consuming the pinned upstream safetensors blob. Do not describe the GGUF as independently reproducible until that is resolved.

## GitHub storage is not only an upload limit

GitHub's regular Git object limit is 100 MiB per file. Files over 50 MiB trigger a warning; files over 100 MiB are blocked. GitHub recommends repositories remain ideally below 1 GB and strongly recommends staying below 5 GB. See [GitHub's large-file guidance](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github).

The verified GGUF is 105,454,144 bytes (approximately 100.57 MiB), so it exceeds the regular Git single-file limit. Compressing a quantized GGUF is not a reliable solution; the exact artifact should be stored as lossless chunks.

Git LFS is an option, but it stores a pointer in Git and the binary separately. Git LFS usage has plan quotas and downloads consume bandwidth; see [Git LFS](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-git-large-file-storage) and [LFS billing](https://docs.github.com/en/billing/concepts/product-billing/git-lfs). A GitHub Release asset is another binary-distribution option. Neither is necessary if the model is stored as several ordinary Git blobs below the per-file limit.

## Selected repository strategy: lossless chunks

The verified GGUF has been split locally into three lossless binary parts, each no larger than 35 MiB:

| Part | Exact bytes |
|---|---:|
| `SmolLM2-135M-Instruct-Q4_K_M.gguf.part000` | 36,700,160 |
| `SmolLM2-135M-Instruct-Q4_K_M.gguf.part001` | 36,700,160 |
| `SmolLM2-135M-Instruct-Q4_K_M.gguf.part002` | 32,053,824 |

A manifest records the size and SHA-256 of every part and the complete artifact. Local reassembly verified all three part hashes, the total byte count, and the original SHA-256. The chunk files and manifest still need to be committed under `research/resonate_model_lab/model_artifact/parts/`; they are not yet in the repository.

The helper `tools/model_lab/package_model_artifact.py` implements:
- `split`: split a local model file into bounded chunks and write a manifest with byte counts and per-part SHA-256 values;
- `assemble`: reassemble the parts in order, verify each part, verify the total byte count, and verify the complete model SHA-256 before publishing the output file.

Example:

```bash
python3 tools/model_lab/package_model_artifact.py assemble \
  --input-dir research/resonate_model_lab/model_artifact/parts \
  --output /tmp/SmolLM2-135M-Instruct-Q4_K_M.gguf \
  --expected-sha256 bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169
```

Do not commit a placeholder, a Git LFS pointer in place of model bytes, or an unverified file.

## Build and user experience

Once the verified parts are present in the repository:
1. A local/offline build step assembles the GGUF from the checked-in parts.
2. The build verifies the exact SHA-256 and byte size before packaging.
3. Android packaging includes the model as a local app asset, with the required runtime libraries and licence notices.
4. At first launch, the app reads the packaged local model; it does not fetch weights or contact a model service.
5. CI and local validation must be able to run with network access disabled. The build must not fetch model weights from Hugging Face, Git LFS, a release URL, or another remote source.

The APK's compressed size, installed footprint, ABI-specific native runtime size, peak RAM and startup latency must be measured separately. The 300,000,000-byte ceiling applies to the complete installed model package, not just the GGUF weights. The model must remain disabled in the app until its local runtime and quality gates are passed.

## Current status

- The exact model is selected, pinned, extracted from the project-owner upload, and SHA-256 verified.
- GGUF structure, tokenizer metadata, and embedded chat template are present.
- The model is split locally into three verified chunks with a manifest; the chunks are not yet committed to the repository.
- Conversion provenance still needs closure against the pinned upstream source weights.
- The project owner has approved all 217 curriculum examples for Resonate model work; technical promotion gates remain separate.
- No model inference, baseline benchmark, fine-tuning, or Android runtime integration has occurred.

This is a build-time bundling plan, not permission to enable model inference or introduce network model access.
