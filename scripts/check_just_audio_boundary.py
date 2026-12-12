#!/usr/bin/env python3
"""Reject reintroduction of the retired just_audio playback dependency."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_IMPORTERS: set[Path] = set()
IMPORT_RE = re.compile(
    r"""^\s*(?:import|export)\s+['"]package:just_audio/""",
    re.MULTILINE,
)


def main() -> int:
    roots = (ROOT / "lib", ROOT / "test")
    importers: set[Path] = set()

    for source_root in roots:
        if not source_root.exists():
            continue
        for path in source_root.rglob("*.dart"):
            if IMPORT_RE.search(path.read_text(encoding="utf-8")):
                importers.add(path.relative_to(ROOT))

    unexpected = sorted(importers - ALLOWED_IMPORTERS)
    missing = sorted(ALLOWED_IMPORTERS - importers)
    if unexpected or missing:
        if unexpected:
            print("Unexpected just_audio imports:", file=sys.stderr)
            for path in unexpected:
                print(f"  {path}", file=sys.stderr)
        if missing:
            print("Expected legacy import boundary changed:", file=sys.stderr)
            for path in missing:
                print(f"  {path}", file=sys.stderr)
        print(
            "The just_audio migration is complete; remove all package imports.",
            file=sys.stderr,
        )
        return 1

    print("No just_audio imports remain in lib/ or test/.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
