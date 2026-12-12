#!/usr/bin/env python3
"""Prevent the retired just_audio dependency and imports from returning."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
IMPORT_RE = re.compile(
    r"""^\s*(?:import|export)\s+['"]package:just_audio/""",
    re.MULTILINE,
)
DEPENDENCY_RE = re.compile(r"^\s*just_audio\s*:", re.MULTILINE)


def main() -> int:
    roots = (ROOT / "lib", ROOT / "test")
    importers: set[Path] = set()

    for source_root in roots:
        if not source_root.exists():
            continue
        for path in source_root.rglob("*.dart"):
            if IMPORT_RE.search(path.read_text(encoding="utf-8")):
                importers.add(path.relative_to(ROOT))

    pubspec = ROOT / "pubspec.yaml"
    has_dependency = DEPENDENCY_RE.search(
        pubspec.read_text(encoding="utf-8")
    ) is not None

    failed = False
    if importers:
        failed = True
        print("Unexpected just_audio imports:", file=sys.stderr)
        for path in sorted(importers):
            print(f"  {path}", file=sys.stderr)

    if has_dependency:
        failed = True
        print(
            "The retired just_audio dependency is declared in pubspec.yaml.",
            file=sys.stderr,
        )

    if failed:
        print(
            "Media3 is the playback authority; do not restore just_audio.",
            file=sys.stderr,
        )
        return 1

    print("No just_audio dependency or imports remain.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
