#!/usr/bin/env python3
"""Prepare an owner-provisioned, pinned SmolLM2 source snapshot for offline conversion."""
from __future__ import annotations
import argparse, hashlib, json, shutil
from pathlib import Path
from package_model_artifact import split_artifact

UPSTREAM_REPOSITORY = "HuggingFaceTB/SmolLM2-135M-Instruct"
UPSTREAM_REVISION = "6b3d851cd28e23bd801765dc95ba124bdbc19d52"
EXPECTED_WEIGHT_SHA256 = "5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c"
EXPECTED_WEIGHT_BYTES = 269060552
REQUIRED_METADATA = ("config.json", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json", "vocab.json", "merges.txt")

def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()

def prepare_snapshot(input_dir: Path, output_dir: Path, expected_weight_sha256: str = EXPECTED_WEIGHT_SHA256, expected_weight_bytes: int = EXPECTED_WEIGHT_BYTES, part_bytes: int = 20 * 1024 * 1024) -> dict:
    if output_dir.exists() and any(output_dir.iterdir()):
        raise ValueError(f"output directory must be empty: {output_dir}")
    weight_file = input_dir / "model.safetensors"
    if not weight_file.is_file():
        raise ValueError(f"missing owner-provisioned source weights: {weight_file}")
    actual_size = weight_file.stat().st_size
    if actual_size != expected_weight_bytes:
        raise ValueError(f"source weight byte count mismatch: expected {expected_weight_bytes}, got {actual_size}")
    actual_sha = sha256_file(weight_file)
    if actual_sha != expected_weight_sha256.lower():
        raise ValueError(f"source weight SHA-256 mismatch: expected {expected_weight_sha256}, got {actual_sha}")
    metadata = {}
    for name in REQUIRED_METADATA:
        source = input_dir / name
        if not source.is_file():
            raise ValueError(f"missing required tokenizer/configuration file: {name}")
        metadata[name] = {"size_bytes": source.stat().st_size, "sha256": sha256_file(source)}
    config = json.loads((input_dir / "config.json").read_text(encoding="utf-8"))
    if config.get("model_type") != "llama" or config.get("architectures") != ["LlamaForCausalLM"] or config.get("hidden_size") != 576 or config.get("num_hidden_layers") != 30 or config.get("vocab_size") != 49152:
        raise ValueError("config.json does not match the pinned SmolLM2-135M architecture")
    tokenizer_config = json.loads((input_dir / "tokenizer_config.json").read_text(encoding="utf-8"))
    template = tokenizer_config.get("chat_template", "")
    if tokenizer_config.get("vocab_size") != 49152 or "<|im_start|>" not in template or "<|im_end|>" not in template:
        raise ValueError("tokenizer_config.json is missing the expected vocabulary or chat template")
    output_dir.mkdir(parents=True, exist_ok=True)
    part_manifest = split_artifact(weight_file, output_dir / "parts", part_bytes=part_bytes)
    metadata_dir = output_dir / "metadata"
    metadata_dir.mkdir()
    for name in REQUIRED_METADATA:
        shutil.copy2(input_dir / name, metadata_dir / name)
    optional = []
    for name in ("generation_config.json",):
        source = input_dir / name
        if source.is_file():
            shutil.copy2(source, metadata_dir / name)
            optional.append(name)
            metadata[name] = {"size_bytes": source.stat().st_size, "sha256": sha256_file(source)}
    result = {
        "upstream_repository": UPSTREAM_REPOSITORY,
        "upstream_revision": UPSTREAM_REVISION,
        "weight_file": "model.safetensors",
        "weight_bytes": actual_size,
        "weight_sha256": actual_sha,
        "part_count": len(part_manifest["parts"]),
        "part_bytes": part_bytes,
        "metadata_files": metadata,
        "optional_metadata_files": optional,
        "network_download_performed_by_script": False,
    }
    (output_dir / "source_snapshot_manifest.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    return result

def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-dir", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--expected-weight-sha256", default=EXPECTED_WEIGHT_SHA256)
    parser.add_argument("--expected-weight-bytes", type=int, default=EXPECTED_WEIGHT_BYTES)
    parser.add_argument("--part-bytes", type=int, default=20 * 1024 * 1024)
    args = parser.parse_args()
    print(json.dumps(prepare_snapshot(args.input_dir, args.output_dir, args.expected_weight_sha256, args.expected_weight_bytes, args.part_bytes), indent=2))
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
