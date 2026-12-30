# Owner-provisioned SmolLM2-135M source snapshot

This directory is the only accepted input location for a reproducible conversion of the pinned SmolLM2-135M Instruct source checkpoint.

**Do not download model weights from CI, the app, or a benchmark script.** The project owner must download the pinned source files separately, verify them locally, and upload the prepared snapshot to this directory.

## Required upstream input

- Repository: `HuggingFaceTB/SmolLM2-135M-Instruct`
- Revision: `6b3d851cd28e23bd801765dc95ba124bdbc19d52`
- `model.safetensors`: 269,060,552 bytes
- Required SHA-256: `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`

Also provide these files from the same immutable revision:
`config.json`, `tokenizer.json`, `tokenizer_config.json`, `special_tokens_map.json`, `vocab.json`, and `merges.txt`. `generation_config.json` is optional.

## Prepare the repository upload

Place the downloaded source files in a local directory, for example `/path/to/SmolLM2-135M-Instruct`, then run:

```bash
python3 tools/model_lab/prepare_source_model_snapshot.py \
  --input-dir /path/to/SmolLM2-135M-Instruct \
  --output-dir /path/to/source_model_artifact
```

The helper refuses any weight file whose exact size or SHA-256 differs from the pinned source. It also checks the model architecture and tokenizer vocabulary/chat-template metadata. It splits the 269 MB weights into 20 MiB parts, records a manifest for every part, copies the tokenizer/configuration files and writes a snapshot manifest containing their SHA-256 hashes. It performs no downloads.

Upload the generated contents, preserving paths, to:
- `research/resonate_model_lab/source_model_artifact/parts/`
- `research/resonate_model_lab/source_model_artifact/metadata/`
- `research/resonate_model_lab/source_model_artifact/source_snapshot_manifest.json`

The parts directory contains its own `manifest.json`. Do not rename, recompress or edit any part after the manifest is created.

## Conversion workflow

Once the owner-provisioned files are present, the workflow `.github/workflows/reproduce-model-quantization.yml` can be run manually or will start when source parts/metadata are updated. It checks out the pinned llama.cpp source and installs conversion dependencies, but it does **not** download model weights or tokenizer files. It assembles the pinned weights from the repository parts, verifies the full SHA-256, converts locally to BF16 GGUF and quantizes to Q4_K_M without an external imatrix corpus.

The earlier CI-generated reproduction artifact is quarantined and is not an approved benchmark or packaging input because its source weights were downloaded by CI. Only a later owner-provisioned reproduction may be considered for promotion.
