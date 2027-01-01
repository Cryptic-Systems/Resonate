#!/usr/bin/env python3
"""Read and validate GGUF header and metadata without loading tensor weights."""
from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path

_VALUE_FORMATS = {
    0: "<B", 1: "<b", 2: "<H", 3: "<h", 4: "<I", 5: "<i",
    6: "<f", 7: "<?", 10: "<Q", 11: "<q", 12: "<d",
}


class GGUFError(ValueError):
    pass


class Reader:
    def __init__(self, path: Path):
        self.path = path
        self.stream = path.open("rb")

    def close(self):
        self.stream.close()

    def read_exact(self, size: int) -> bytes:
        data = self.stream.read(size)
        if len(data) != size:
            raise GGUFError("truncated GGUF metadata")
        return data

    def u32(self) -> int:
        return struct.unpack("<I", self.read_exact(4))[0]

    def u64(self) -> int:
        return struct.unpack("<Q", self.read_exact(8))[0]

    def string(self) -> str:
        size = self.u64()
        if size > 100_000_000:
            raise GGUFError("GGUF string length exceeds safety limit")
        try:
            return self.read_exact(size).decode("utf-8")
        except UnicodeDecodeError as exc:
            raise GGUFError("GGUF metadata contains invalid UTF-8") from exc

    def value(self, value_type: int):
        if value_type == 8:
            return self.string()
        if value_type == 9:
            element_type = self.u32()
            count = self.u64()
            if count > 10_000_000:
                raise GGUFError("GGUF metadata array exceeds safety limit")
            preview = []
            for index in range(count):
                value = self.value(element_type)
                if index < 8 and isinstance(value, (str, int, float, bool)):
                    preview.append(value)
            return {"array_length": count, "preview": preview}
        fmt = _VALUE_FORMATS.get(value_type)
        if fmt is None:
            raise GGUFError(f"unsupported GGUF metadata value type: {value_type}")
        return struct.unpack(fmt, self.read_exact(struct.calcsize(fmt)))[0]


def inspect_gguf(path: Path) -> dict:
    if not path.is_file():
        raise GGUFError(f"GGUF file does not exist: {path}")
    reader = Reader(path)
    try:
        if reader.read_exact(4) != b"GGUF":
            raise GGUFError("invalid GGUF magic")
        version = reader.u32()
        if version not in {2, 3}:
            raise GGUFError(f"unsupported GGUF version: {version}")
        tensor_count = reader.u64()
        metadata_count = reader.u64()
        if tensor_count == 0 or tensor_count > 1_000_000:
            raise GGUFError("invalid GGUF tensor count")
        if metadata_count == 0 or metadata_count > 100_000:
            raise GGUFError("invalid GGUF metadata count")
        metadata = {}
        for _ in range(metadata_count):
            key = reader.string()
            if key in metadata:
                raise GGUFError(f"duplicate GGUF metadata key: {key}")
            value_type = reader.u32()
            metadata[key] = reader.value(value_type)
        return {
            "path": str(path),
            "size_bytes": path.stat().st_size,
            "version": version,
            "tensor_count": tensor_count,
            "metadata_count": metadata_count,
            "metadata": metadata,
            "metadata_end_offset": reader.stream.tell(),
        }
    finally:
        reader.close()


def validate(report: dict, expected_architecture: str | None,
             expected_vocab_size: int | None, require_chat_template: bool) -> list[str]:
    metadata = report["metadata"]
    errors = []
    architecture = metadata.get("general.architecture")
    if expected_architecture and architecture != expected_architecture:
        errors.append(f"expected architecture {expected_architecture!r}, got {architecture!r}")
    if expected_vocab_size is not None:
        vocab = metadata.get("tokenizer.ggml.tokens", {}).get("array_length")
        if vocab != expected_vocab_size:
            errors.append(f"expected tokenizer vocabulary {expected_vocab_size}, got {vocab!r}")
    template = metadata.get("tokenizer.chat_template")
    if require_chat_template:
        if not isinstance(template, str) or not template.strip():
            errors.append("embedded tokenizer.chat_template is missing")
        elif "<|im_start|>" not in template or "<|im_end|>" not in template:
            errors.append("embedded chat template does not contain expected SmolLM message tokens")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--expected-architecture", default="llama")
    parser.add_argument("--expected-vocab-size", type=int, default=49152)
    parser.add_argument("--require-chat-template", action="store_true")
    args = parser.parse_args()
    try:
        report = inspect_gguf(args.gguf)
        errors = validate(report, args.expected_architecture,
                          args.expected_vocab_size, args.require_chat_template)
    except (OSError, GGUFError) as exc:
        print(json.dumps({"valid": False, "error": str(exc)}, indent=2))
        return 2
    metadata = report["metadata"]
    template = metadata.get("tokenizer.chat_template", "")
    output = {
        "valid": not errors,
        "path": report["path"],
        "size_bytes": report["size_bytes"],
        "gguf_version": report["version"],
        "tensor_count": report["tensor_count"],
        "metadata_count": report["metadata_count"],
        "architecture": metadata.get("general.architecture"),
        "model_name": metadata.get("general.name"),
        "context_length": metadata.get("llama.context_length"),
        "vocabulary_size": metadata.get("tokenizer.ggml.tokens", {}).get("array_length"),
        "tokenizer_model": metadata.get("tokenizer.ggml.model"),
        "pre_tokenizer": metadata.get("tokenizer.ggml.pre"),
        "chat_template_chars": len(template) if isinstance(template, str) else 0,
        "metadata_end_offset": report["metadata_end_offset"],
        "errors": errors,
        "scope": "GGUF header and metadata only; no tensor loading or inference",
    }
    print(json.dumps(output, indent=2))
    return 0 if not errors else 3


if __name__ == "__main__":
    raise SystemExit(main())
