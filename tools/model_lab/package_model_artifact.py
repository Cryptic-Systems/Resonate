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


def _manifest_layout(manifest: dict) -> tuple[list[dict], int, str]:
    """Read either the helper's v1 manifest or the repository upload manifest."""
    if manifest.get("format_version") == 1:
        parts = manifest.get("parts")
        total_size = manifest.get("source_size_bytes")
        digest = manifest.get("sha256")
        name_key = "name"
    elif manifest.get("format") == "lossless_fixed_size_chunks":
        parts = manifest.get("parts")
        total_size = manifest.get("original_size_bytes")
        digest = manifest.get("original_sha256")
        name_key = "file"
    else:
        raise ValueError("unsupported model-part manifest format")

    if not isinstance(parts, list) or not parts:
        raise ValueError("manifest must contain a non-empty parts list")
    if not isinstance(total_size, int) or total_size <= 0:
        raise ValueError("manifest must contain a positive total byte size")
    if not isinstance(digest, str) or len(digest) != 64:
        raise ValueError("manifest must contain a SHA-256 digest")

    normalized = []
    seen = set()
    for part in parts:
        if not isinstance(part, dict):
            raise ValueError("invalid part entry in manifest")
        name = part.get(name_key)
        size = part.get("size_bytes")
        part_digest = part.get("sha256")
        if not isinstance(name, str) or not name or Path(name).name != name:
            raise ValueError("invalid model part filename in manifest")
        if name in seen:
            raise ValueError("duplicate model part filename in manifest")
        seen.add(name)
        if not isinstance(size, int) or size < 0:
            raise ValueError(f"invalid model part size: {name}")
        if not isinstance(part_digest, str) or len(part_digest) != 64:
            raise ValueError(f"invalid model part SHA-256: {name}")
        normalized.append({"name": name, "size_bytes": size, "sha256": part_digest})
    return normalized, total_size, digest


def assemble_artifact(input_dir: Path, output: Path, expected_sha256: str | None = None) -> dict:
    manifest_path = input_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    parts, expected_size, manifest_digest = _manifest_layout(manifest)
    expected_digest = expected_sha256 or manifest_digest
    if not isinstance(expected_digest, str) or len(expected_digest) != 64:
        raise ValueError("expected SHA-256 must contain 64 hexadecimal characters")
    if expected_digest.lower() != manifest_digest.lower():
        raise ValueError("expected SHA-256 does not match manifest SHA-256")

    output.parent.mkdir(parents=True, exist_ok=True)
    full_digest = hashlib.sha256()
    total_size = 0
    fd, temp_name = tempfile.mkstemp(prefix=output.name + ".", suffix=".tmp", dir=output.parent)
    try:
        with os.fdopen(fd, "wb") as target:
            for part in parts:
                name = part["name"]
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
                if part_size != part["size_bytes"]:
                    raise ValueError(f"model part size mismatch: {name}")
                if part_digest.hexdigest() != part["sha256"]:
                    raise ValueError(f"model part SHA-256 mismatch: {name}")
                total_size += part_size
        if total_size != expected_size:
            raise ValueError("reassembled model size does not match manifest")
        actual_digest = full_digest.hexdigest()
        if actual_digest != expected_digest.lower():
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
