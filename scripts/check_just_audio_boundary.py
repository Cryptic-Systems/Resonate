#!/usr/bin/env python3
"""Keep the remaining just_audio dependency inside the explicit legacy seam.

This is a temporary migration guard, not an endorsement of the legacy engine.
Once MusicProvider and EnginePair have been migrated to PlaybackEngineSession,
change the allowlist to an empty set and remove the dependency and DSP patch.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_IMPORTERS = {
    Path("lib/providers/music_provider.dart"),
    Path("lib/playback/engine_pair.dart"),
    Path("lib/services/voice_cue_service.dart"),
}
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
            "Update the allowlist only when the corresponding legacy playback "
            "path has been migrated and tested.",
            file=sys.stderr,
        )
        return 1

    print(
        "just_audio imports remain confined to the two explicitly tracked "
        "legacy playback files."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
