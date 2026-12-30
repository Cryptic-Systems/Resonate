# Reproducible SmolLM2-135M quantization

## Current status

A first Resonate reproduction attempt converted the pinned upstream weights to BF16 GGUF and quantized them to Q4_K_M. It produced a 105,453,920-byte artifact with SHA-256 `6a8a7b7ec6f68257c79a74f78e1a1ea0af238b8812dbc6d26d527509cc0a303a`. The source weight SHA matched the pinned upstream file.

However, that attempt downloaded the source weights inside GitHub Actions. This violates the Model Lab's owner-provisioned/no-CI-model-download rule. The artifact is **quarantined** and is not eligible for benchmark, training, or APK packaging. Its hash is retained in `approved_candidate_lock.json` for audit only.

## Approved reproduction inputs

- Upstream repository: `HuggingFaceTB/SmolLM2-135M-Instruct`
- Immutable revision: `6b3d851cd28e23bd801765dc95ba124bdbc19d52`
- Source file: `model.safetensors`
- Required source size: `269060552` bytes
- Required source SHA-256: `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`
- Required local tokenizer/configuration files: `config.json`, `tokenizer.json`, `tokenizer_config.json`, `special_tokens_map.json`, `vocab.json`, `merges.txt`
- Conversion/quantization source: llama.cpp commit `fc83a9e58479e4dd70054daa7afe5184c1bbe545` (release b3991)
- Converter: `convert_hf_to_gguf.py`, output type BF16
- Quantizer: `llama-quantize`, output type `Q4_K_M`
- Importance matrix: none.

## Owner-provisioned source snapshot

Follow [source model provisioning](source_model_artifact/README.md). The project owner downloads the exact pinned source snapshot outside CI and runs `tools/model_lab/prepare_source_model_snapshot.py`. The helper verifies the exact weight size/SHA, checks architecture and tokenizer metadata, splits weights into 20 MiB parts and records hashes for all supplied metadata files. The generated parts and metadata are then uploaded into `source_model_artifact/` in the repository.

The replacement workflow `.github/workflows/reproduce-model-quantization.yml` runs only against those repository-provisioned parts. It checks out pinned llama.cpp source code and installs conversion dependencies, but never downloads model weights or tokenizer files. It assembles the weights locally from the committed parts, verifies their exact SHA-256, converts and quantizes.

## Promotion rules

- Do not use the quarantined CI-generated artifact for benchmark, training or packaging.
- The third-party artifact remains a historical reference only; its conversion input remains unattested.
- A new owner-provisioned conversion output is not selected automatically. Verify its exact hash, size, GGUF metadata and offline inference behaviour before updating the candidate lock.
- This is quantization, not model training or fine-tuning. No training data, validation data, held-out data, teacher output or private user data is used.
