#!/usr/bin/env python3
"""Split and reassemble a pinned local model artifact without recompression."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import tempfile
from pathlib import Path

DEFAULT_PART_BYTES = 35 * 1024 * 1024
MAX_PART_BYTES = 45 * 1024 * 1024


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def split_artifact(source: Path, output_dir: Path, part_bytes: int = DEFAULT_PART_BYTES) -> dict:
    if not source.is_file():
        raise ValueError(f"model artifact does not exist: {source}")
    if part_bytes <= 0 or part_bytes > MAX_PART_BYTES:
        raise ValueError(f"part size must be between 1 and {MAX_PART_BYTES} bytes")
    output_dir.mkdir(parents=True, exist_ok=True)
    if any(output_dir.iterdir()):
        raise ValueError(f"output directory must be empty: {output_dir}")

    source_size = source.stat().st_size
    parts = []
    full_digest = hashlib.sha256()
    with source.open("rb") as input_stream:
        index = 1
        while True:
            block = input_stream.read(part_bytes)
            if not block:
                break
            name = f"part-{index:04d}.bin"
            destination = output_dir / name
            destination.write_bytes(block)
            full_digest.update(block)
            parts.append({
                "name": name,
                "size_bytes": len(block),
                "sha256": hashlib.sha256(block).hexdigest(),
            })
            index += 1

    manifest = {
        "format_version": 1,
        "source_filename": source.name,
        "source_size_bytes": source_size,
        "sha256": full_digest.hexdigest(),
        "part_size_bytes": part_bytes,
        "parts": parts,
    }
    (output_dir / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return manifest


def assemble_artifact(input_dir: Path, output: Path, expected_sha256: str | None = None) -> dict:
    manifest_path = input_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("format_version") != 1 or not isinstance(manifest.get("parts"), list):
        raise ValueError("unsupported or malformed model-part manifest")
    expected_digest = expected_sha256 or manifest.get("sha256")
    if not isinstance(expected_digest, str) or len(expected_digest) != 64:
        raise ValueError("manifest must contain a SHA-256 digest")

    output.parent.mkdir(parents=True, exist_ok=True)
    full_digest = hashlib.sha256()
    total_size = 0
    fd, temp_name = tempfile.mkstemp(prefix=output.name + ".", suffix=".tmp", dir=output.parent)
    try:
        with os.fdopen(fd, "wb") as target:
            for part in manifest["parts"]:
                name = part.get("name")
                if not isinstance(name, str) or Path(name).name != name:
                    raise ValueError("invalid model part filename in manifest")
                source = input_dir / name
                if not source.is_file():
                    raise ValueError(f"missing model part: {name}")
                part_digest = hashlib.sha256()
                part_size = 0
                with source.open("rb") as input_stream:
                    for block in iter(lambda: input_stream.read(1024 * 1024), b""):
                        target.write(block)
                        part_digest.update(block)
                        full_digest.update(block)
                        part_size += len(block)
                if part_size != part.get("size_bytes"):
                    raise ValueError(f"model part size mismatch: {name}")
                if part_digest.hexdigest() != part.get("sha256"):
                    raise ValueError(f"model part SHA-256 mismatch: {name}")
                total_size += part_size
        if total_size != manifest.get("source_size_bytes"):
            raise ValueError("reassembled model size does not match manifest")
        actual_digest = full_digest.hexdigest()
        if actual_digest != expected_digest:
            raise ValueError("reassembled model SHA-256 does not match expected digest")
        os.replace(temp_name, output)
    except Exception:
        try:
            os.unlink(temp_name)
        except FileNotFoundError:
            pass
        raise
    return {"output": str(output), "size_bytes": total_size, "sha256": actual_digest}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    split = commands.add_parser("split", help="split a local model file into Git-friendly parts")
    split.add_argument("--input", type=Path, required=True)
    split.add_argument("--output-dir", type=Path, required=True)
    split.add_argument("--part-bytes", type=int, default=DEFAULT_PART_BYTES)
    assemble = commands.add_parser("assemble", help="verify and reassemble model parts")
    assemble.add_argument("--input-dir", type=Path, required=True)
    assemble.add_argument("--output", type=Path, required=True)
    assemble.add_argument("--expected-sha256")
    args = parser.parse_args()

    if args.command == "split":
        result = split_artifact(args.input, args.output_dir, args.part_bytes)
    else:
        result = assemble_artifact(args.input_dir, args.output, args.expected_sha256)
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
