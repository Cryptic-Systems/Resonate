#!/usr/bin/env python3
"""Keep the remaining just_audio dependency inside the explicit legacy seam.

This is a temporary migration guard, not an endorsement of the legacy engine.
As the remaining legacy playback path is migrated out of MusicProvider,
remove its import from the allowlist, then remove the dependency and DSP patch.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_IMPORTERS = {
    Path("lib/providers/music_provider.dart"),
}
IMPORT_RE = re.compile(
    r"""^\s*(?:import|export)\s+['"]package:just_audio/""",
    re.MULTILINE,
)
LEGACY_EFFECT_RE = re.compile(r"\\bAndroidEqualizer\\b")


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
    provider_path = ROOT / "lib/providers/music_provider.dart"
    provider_source = provider_path.read_text(encoding="utf-8")
    legacy_effects = LEGACY_EFFECT_RE.findall(provider_source)

    if unexpected or missing or legacy_effects:
        if unexpected:
            print("Unexpected just_audio imports:", file=sys.stderr)
            for path in unexpected:
                print(f"  {path}", file=sys.stderr)
        if missing:
            print("Expected legacy import boundary changed:", file=sys.stderr)
            for path in missing:
                print(f"  {path}", file=sys.stderr)
        if legacy_effects:
            print(
                "Legacy decks must not construct a parallel Android EQ effect; "
                f"found: {sorted(set(legacy_effects))}",
                file=sys.stderr,
            )
        print(
            "Update the allowlist only when the corresponding legacy playback "
            "path has been migrated and tested.",
            file=sys.stderr,
        )
        return 1

    print(
        "just_audio remains confined to MusicProvider; legacy decks do not "
        "construct a parallel Android EQ pipeline."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
