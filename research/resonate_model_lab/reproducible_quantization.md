# Reproducible SmolLM2-135M quantization

## Current status

The owner-provisioned Resonate reproduction completed successfully in workflow run 52787223313. The project owner uploaded the exact pinned source checkpoint and tokenizer/configuration assets to draft release 504012764. The explicitly approved build-time workflow retrieved only those exact release assets, verified release identity, draft status, asset IDs, names, sizes and API digests, then independently verified the downloaded bytes before conversion.

The resulting Q4_K_M artifact is 105,453,920 bytes with SHA-256 `6a8a7b7ec6f68257c79a74f78e1a1ea0af238b8812dbc6d26d527509cc0a303a`. It is recorded in `approved_candidate_lock.json` as the owner-provisioned reproduction. This closes source-input provenance under the owner's explicit build-time CI retrieval exception. It does not establish inference quality, network isolation, Android runtime compatibility or production eligibility.

The quantizer reported that 180 of 210 tensors required fallback quantization. Preserve this warning in all evaluation reports; do not describe the artifact as every tensor using pure Q4_K blocks. The GGUF header/metadata audit passed, but it did not load tensors or execute inference.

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
