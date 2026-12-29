#!/usr/bin/env python3
"""Audit a complete local model package size and produce a SHA-256 file manifest."""
import argparse
import hashlib
import json
import sys
from pathlib import Path

DEFAULT_LIMIT_MB = 300
BYTES_PER_MB = 1_000_000


def digest_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", help="Model file or complete model-package directory")
    parser.add_argument("--limit-mb", type=int, default=DEFAULT_LIMIT_MB)
    parser.add_argument("--manifest", help="Optional path to write the JSON manifest")
    args = parser.parse_args()
    root = Path(args.package)
    if not root.exists():
        raise ValueError(f"Package path does not exist: {root}")
    if args.limit_mb <= 0:
        raise ValueError("--limit-mb must be positive")

    paths = [root] if root.is_file() else sorted(root.rglob("*"))
    entries = []
    total = 0
    for path in paths:
        if path.is_symlink():
            raise ValueError(f"Symlinks are not allowed in a package audit: {path}")
        if not path.is_file():
            continue
        size = path.stat().st_size
        total += size
        entries.append({
            "path": path.name if root.is_file() else str(path.relative_to(root)),
            "size_bytes": size,
            "sha256": digest_file(path)
        })

    limit = args.limit_mb * BYTES_PER_MB
    report = {
        "package": str(root),
        "file_count": len(entries),
        "total_bytes": total,
        "total_mb": round(total / BYTES_PER_MB, 3),
        "limit_mb": args.limit_mb,
        "within_limit": total <= limit,
        "files": entries
    }
    rendered = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    if args.manifest:
        Path(args.manifest).write_text(rendered, encoding="utf-8")
    print(rendered, end="")
    return 0 if total <= limit else 2


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
