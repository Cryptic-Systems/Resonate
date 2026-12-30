# Model artifact storage and offline APK packaging

## Product requirement

The selected model must ship inside Resonate. A user must not need to download model weights separately, sign in to a model provider, or connect to the internet to use Companion inference. The app must load the model from local packaged storage. This document describes repository/build-time handling only; it does not claim that an Android inference runtime is integrated.

## Pinned artifact

- Repository: `lmstudio-community/SmolLM2-135M-Instruct-GGUF`
- Immutable revision: `bc0c9750aafd6018c0bf14262d2e6a58017bf500`
- File: `SmolLM2-135M-Instruct-Q4_K_M.gguf`
- Publisher-reported size: 105 MB (not an exact byte count)
- Published SHA-256: `bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169`
- Published Xet hash: `4f2c8afe65b92497643dbee5024827d8fd18d3688a92e8dcdb7822e548d72948`
- Upstream quantizer: bartowski; reported llama.cpp release b3991
- Model licence metadata: Apache 2.0; the third-party GGUF conversion and its provenance remain distinct from the upstream model.

The exact downloaded byte size and the GGUF's embedded tokenizer/chat-template metadata still need local verification. A published rounded size is not a substitute for the exact-byte package audit.

## GitHub storage is not only an upload limit

GitHub's regular Git object limit is 100 MiB per file. Files over 50 MiB trigger a warning; files over 100 MiB are blocked. GitHub recommends repositories remain ideally below 1 GB and strongly recommends staying below 5 GB. See [GitHub's large-file guidance](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github).

The publisher reports this GGUF as 105 MB. That is approximately 100.14 MiB if interpreted as decimal MB, so it is close to and potentially just above GitHub's 100 MiB single-file limit. The exact byte count has not yet been verified. Compressing a quantized GGUF may not reduce it enough; we must measure rather than assume.

Git LFS is an option, but it stores a pointer in Git and the binary separately. Git LFS usage has plan quotas and downloads consume bandwidth; see [Git LFS](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-git-large-file-storage) and [LFS billing](https://docs.github.com/en/billing/concepts/product-billing/git-lfs). A GitHub Release asset is another binary-distribution option. Neither is necessary if the model is stored as several ordinary Git blobs below the per-file limit.

## Selected repository strategy: lossless chunks

Prefer storing the exact GGUF as three lossless binary parts of at most 35 MiB each in the repository, rather than relying on compression. This keeps every individual Git file below GitHub's 50 MiB warning threshold while adding roughly the model's actual size to the repository. The repository-size guidance leaves room for a one-time ~105 MB artifact, subject to checking the repository's actual size.

The helper `tools/model_lab/package_model_artifact.py` implements:
- `split`: split a local model file into bounded chunks and write a manifest with byte counts and per-part SHA-256 values;
- `assemble`: reassemble the parts in order, verify each part, verify the total byte count, and verify the complete model SHA-256 before publishing the output file.

Example after the exact GGUF is available locally:

```bash
python3 tools/model_lab/package_model_artifact.py split \
  --input /path/to/SmolLM2-135M-Instruct-Q4_K_M.gguf \
  --output-dir research/resonate_model_lab/model_artifact/parts

python3 tools/model_lab/package_model_artifact.py assemble \
  --input-dir research/resonate_model_lab/model_artifact/parts \
  --output /tmp/SmolLM2-135M-Instruct-Q4_K_M.gguf \
  --expected-sha256 bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169
```

The parts and manifest should be committed only after the exact model hash is verified. Do not commit a placeholder, a Git LFS pointer in place of model bytes, or an unverified file.

## Build and user experience

Once the verified parts are present in the repository:
1. A local/offline build step assembles the GGUF from the checked-in parts.
2. The build verifies the exact SHA-256 and byte size before packaging.
3. Android packaging includes the model as a local app asset, with the required runtime libraries and licence notices.
4. At first launch, the app reads the packaged local model; it does not fetch weights or contact a model service.
5. CI and local validation must be able to run with network access disabled. The build must not fetch model weights from Hugging Face, Git LFS, a release URL, or another remote source.

The APK's compressed size, installed footprint, ABI-specific native runtime size, peak RAM and startup latency must be measured separately. The 300,000,000-byte ceiling applies to the complete installed model package, not just the GGUF weights. The model must remain disabled in the app until its local runtime and quality gates are passed.

## Current status

- The exact model is selected and pinned.
- The project owner has approved the musical corpus for Resonate model work.
- The chunking/reassembly helper and tests are committed.
- The model binary has **not** been downloaded or added to the repository. The current execution environment cannot resolve external hosts, so the artifact could not be transferred here.
- No model inference, baseline benchmark, fine-tuning, or Android runtime integration has occurred.

This is a build-time bundling plan, not permission to enable model inference or introduce network model access.
