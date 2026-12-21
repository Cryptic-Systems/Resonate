#!/usr/bin/env python3
"""Import the audited DJ SFX packs as a deduplicated, versioned asset catalogue.

The original 7z files are retained under tools/source_archives (outside Flutter's
asset roots). Only validated unique PCM24 WAVs are copied into assets/sfx/catalog.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
ASSET_ROOT = ROOT / "assets" / "sfx"
ARCHIVE_DIR = ASSET_ROOT
SOURCE_ARCHIVE_DIR = ROOT / "tools" / "source_archives" / "dj_sfx"
CATALOG_ROOT = ASSET_ROOT / "catalog"
MANIFEST = ASSET_ROOT / "catalog.json"
KOTLIN_CATALOG = ROOT / "android/app/src/main/kotlin/com/Aetherion/Resonate/export/OfflineMixSfxCatalog.kt"
DART_CATALOG_PATHS = ROOT / "lib/data/dj_sfx_asset_paths.g.dart"
ARCHIVE_NAMES = (
    "resonate_dj_sfx_batch_1.7z",
    "resonate_dj_sfx_batch_2.7z",
    "resonate_special_sfx.7z",
)
LEGACY_ASSETS = (
    "airhorn.wav",
    "gunshot.wav",
    "impact.wav",
    "rewind.wav",
    "vinyl_scratch.wav",
    "whoosh.wav",
)
AUDIO_EXTENSIONS = {".wav", ".wave"}
MAX_MEMBER_BYTES = 100 * 1024 * 1024
MAX_TOTAL_BYTES = 2 * 1024 * 1024 * 1024
MAX_ASSET_BYTES = 8 * 1024 * 1024
MAX_DURATION_SECONDS = 10.0


def run(args: list[str]) -> str:
    return subprocess.run(
        args, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    ).stdout


def parse_listing(text: str) -> list[dict[str, str]]:
    entries: list[dict[str, str]] = []
    current: dict[str, str] = {}
    for line in text.splitlines():
        if not line.strip():
            if current.get("Path"):
                entries.append(current)
            current = {}
        elif " = " in line:
            key, value = line.split(" = ", 1)
            current[key] = value
    if current.get("Path"):
        entries.append(current)
    return entries


def safe_member_path(raw: str) -> PurePosixPath:
    normalized = raw.replace("\\", "/")
    path = PurePosixPath(normalized)
    if (
        path.is_absolute()
        or re.match(r"^[A-Za-z]:", normalized)
        or any(part in ("", ".", "..") for part in path.parts)
    ):
        raise ValueError(f"Unsafe archive path: {raw!r}")
    return path


def probe(path: Path) -> dict:
    data = json.loads(
        run([
            "ffprobe", "-v", "error", "-show_entries",
            "format=duration,size:stream=codec_type,codec_name,sample_rate,channels,bits_per_sample,bits_per_raw_sample",
            "-of", "json", str(path),
        ])
    )
    audio = [stream for stream in data.get("streams", []) if stream.get("codec_type") == "audio"]
    if len(audio) != 1:
        raise ValueError("Expected exactly one audio stream")
    stream = audio[0]
    metadata = {
        "codec": stream.get("codec_name"),
        "sampleRate": int(stream["sample_rate"]) if stream.get("sample_rate") else 0,
        "channels": int(stream["channels"]) if stream.get("channels") else 0,
        "bitsPerSample": int(stream.get("bits_per_raw_sample") or stream.get("bits_per_sample") or 0),
        "durationSeconds": float(data["format"]["duration"]),
    }
    if metadata["codec"] != "pcm_s24le":
        raise ValueError(f"Expected PCM24 WAV, got {metadata['codec']}")
    if metadata["sampleRate"] != 48_000 or metadata["channels"] not in (1, 2):
        raise ValueError("Expected 48 kHz mono or stereo WAV")
    if metadata["bitsPerSample"] != 24:
        raise ValueError("Expected 24-bit PCM samples")
    if not 0 < metadata["durationSeconds"] <= MAX_DURATION_SECONDS:
        raise ValueError("Asset duration is outside the supported 0–10 second range")
    if path.stat().st_size > MAX_ASSET_BYTES:
        raise ValueError(f"Asset exceeds {MAX_ASSET_BYTES} byte decode limit")
    return metadata


def slug(value: str) -> str:
    value = re.sub(r"[^a-z0-9]+", "-", value.lower()).strip("-")
    return value or "effect"


def classify_usage(category: str) -> str:
    if category in {"interface", "notifications"}:
        return "ui"
    if category == "logo-stings":
        return "branding"
    return "dj"


def main() -> int:
    archives = [
        (ARCHIVE_DIR / name) if (ARCHIVE_DIR / name).is_file()
        else (SOURCE_ARCHIVE_DIR / name)
        for name in ARCHIVE_NAMES
    ]
    missing = [str(path) for path in archives if not path.is_file()]
    if missing:
        raise SystemExit("Missing expected SFX archives: " + ", ".join(missing))

    records: list[dict] = []
    errors: list[str] = []
    total_uncompressed = 0
    temp_root = Path(tempfile.mkdtemp(prefix="resonate-sfx-import-"))
    for archive in archives:
        run(["7z", "t", "-y", str(archive)])
        entries = parse_listing(run(["7z", "l", "-slt", str(archive)]))
        archive_bad = False
        for entry in entries:
            raw = entry.get("Path", "")
            if raw == str(archive):
                continue
            try:
                safe_member_path(raw)
                if "L" in entry.get("Attributes", ""):
                    raise ValueError(f"Symbolic link is not accepted: {raw}")
                size = int(entry.get("Size", "0"))
                if size < 0 or size > MAX_MEMBER_BYTES:
                    raise ValueError(f"Archive member exceeds 100 MiB: {raw}")
                total_uncompressed += size
                if total_uncompressed > MAX_TOTAL_BYTES:
                    raise ValueError("Archive expansion exceeds 2 GiB")
            except (ValueError, TypeError) as error:
                errors.append(f"{archive.name}: {error}")
                archive_bad = True
        if archive_bad:
            continue

        destination = temp_root / archive.stem
        destination.mkdir()
        subprocess.run(
            ["7z", "x", "-y", f"-o{destination}", str(archive)],
            check=True,
        )
        for file in sorted(
            item for item in destination.rglob("*")
            if item.is_file() and item.suffix.lower() in AUDIO_EXTENSIONS
        ):
            relative = file.relative_to(destination).as_posix()
            digest = hashlib.sha256(file.read_bytes()).hexdigest()
            try:
                metadata = probe(file)
                category = slug(file.parent.name)
                stem = slug(file.stem)
                asset_id = f"{category}-{stem}-{digest[:10]}"
                records.append({
                    "id": asset_id,
                    "name": file.stem.replace("-", " ").replace("_", " ").title(),
                    "category": category,
                    "usage": classify_usage(category),
                    "path": "",
                    "sha256": digest,
                    "sizeBytes": file.stat().st_size,
                    "sourceArchive": archive.name,
                    "sourcePath": relative,
                    **metadata,
                })
            except (subprocess.CalledProcessError, ValueError, KeyError, json.JSONDecodeError) as error:
                errors.append(f"{archive.name}:{relative}: {error}")

    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1

    # Exact-content deduplication. Choose the first archive/path deterministically.
    by_hash: dict[str, dict] = {}
    for record in sorted(records, key=lambda item: (item["sourceArchive"], item["sourcePath"])):
        by_hash.setdefault(record["sha256"], record)
    unique = sorted(by_hash.values(), key=lambda item: item["id"])
    if len(records) != 270 or len(unique) != 203:
        raise SystemExit(
            f"Unexpected SFX inventory: {len(records)} files, {len(unique)} unique; "
            "expected 270 files and 203 unique files. Re-audit before importing."
        )
    if len({item["id"] for item in unique}) != len(unique):
        raise SystemExit("Stable SFX ID collision detected")

    # Replace only this generated catalogue; source packs remain untouched until
    # all archive and audio validation has succeeded.
    if CATALOG_ROOT.exists():
        shutil.rmtree(CATALOG_ROOT)
    CATALOG_ROOT.mkdir(parents=True)
    for record in unique:
        extracted = temp_root / Path(record["sourceArchive"]).stem / record["sourcePath"]
        category_dir = CATALOG_ROOT / record["category"]
        category_dir.mkdir(parents=True, exist_ok=True)
        target = category_dir / f"{record['id']}.wav"
        shutil.copyfile(extracted, target)
        if hashlib.sha256(target.read_bytes()).hexdigest() != record["sha256"]:
            raise SystemExit(f"Copied SFX hash mismatch: {record['id']}")
        record["path"] = target.relative_to(ROOT).as_posix()
    shutil.rmtree(temp_root, ignore_errors=True)

    manifest = {
        "schemaVersion": 1,
        "assetCount": len(unique),
        "duplicateFilesRemoved": len(records) - len(unique),
        "sampleFormat": "PCM24",
        "sampleRate": 48_000,
        "assets": unique,
    }
    MANIFEST.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    legacy_alias_names = {
        "whoosh": ("whooshes", "whoosh-medium-medium"),
        "impact": ("impacts", "impact-heavy-firm"),
        "rewind": ("reverse-whooshes", "reverse-whoosh-medium-strong"),
    }
    aliases: dict[str, str] = {}
    alias_records: dict[str, dict] = {}
    for alias, (category, stem) in legacy_alias_names.items():
        match = next(
            item for item in unique
            if item["category"] == category
            and Path(item["sourcePath"]).stem == stem
        )
        aliases[alias] = match["path"]
        alias_records[alias] = match

    kotlin_lines = [
        "package com.Aetherion.Resonate.export",
        "",
        "import java.security.MessageDigest",
        "",
        "/** Generated from assets/sfx/catalog.json; do not edit by hand. */",
        "internal object OfflineMixSfxCatalog {",
        "    internal data class ApprovedAsset(",
        "        val path: String,",
        "        val sha256: String,",
        "        val sizeBytes: Int,",
        "        val durationMs: Int,",
        "    )",
        "",
        "    val APPROVED_ASSETS: Map<String, ApprovedAsset> = mapOf(",
    ]
    kotlin_lines.extend(
        f'        "{item["id"]}" to ApprovedAsset("{item["path"]}", "{item["sha256"]}", {item["sizeBytes"]}, {int(item["durationSeconds"] * 1000 + 0.5)}),'
        for item in unique if item["usage"] == "dj"
    )
    kotlin_lines.extend(
        f'        "{alias}" to ApprovedAsset("{item["path"]}", "{item["sha256"]}", {item["sizeBytes"]}, {int(item["durationSeconds"] * 1000 + 0.5)}),'
        for alias, item in sorted(alias_records.items())
    )
    kotlin_lines.extend([
        "    )",
        "",
        "    fun verifyAssetBytes(assetId: String, bytes: ByteArray) {",
        "        val approved = APPROVED_ASSETS[assetId]",
        '            ?: throw IllegalArgumentException("SFX asset is not in the approved catalogue: $assetId")',
        "        verifyBytes(bytes, approved.sha256, approved.sizeBytes, assetId)",
        "    }",
        "",
        "    internal fun verifyBytes(",
        "        bytes: ByteArray,",
        "        expectedSha256: String,",
        "        expectedSizeBytes: Int,",
        '        assetId: String = "test asset",',
        "    ) {",
        "        require(bytes.size == expectedSizeBytes) {",
        '            "SFX asset $assetId has ${bytes.size} bytes; expected $expectedSizeBytes."',
        "        }",
        '        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)',
        '        val actual = digest.joinToString("") {',
        "            (it.toInt() and 0xff).toString(16).padStart(2, '0')",
        "        }",
        "        require(actual == expectedSha256) {",
        '            "SFX asset $assetId failed SHA-256 integrity verification."',
        "        }",
        "    }",
        "}",
    ])
    KOTLIN_CATALOG.write_text("\n".join(kotlin_lines) + "\n", encoding="utf-8")

    dart_entries = "\n".join(
        f'  "{item["id"]}": "{item["path"]}",' for item in unique if item["usage"] == "dj"
    )
    dart_aliases = "\n".join(
        f'  "{alias}": "{path}",' for alias, path in sorted(aliases.items())
    )
    dart_duration_entries = "\n".join(
        f'  "{item["id"]}": {int(item["durationSeconds"] * 1000 + 0.5)},'
        for item in unique if item["usage"] == "dj"
    )
    dart_duration_aliases = "\n".join(
        f'  "{alias}": {int(item["durationSeconds"] * 1000 + 0.5)},'
        for alias, item in sorted(alias_records.items())
    )
    DART_CATALOG_PATHS.parent.mkdir(parents=True, exist_ok=True)
    DART_CATALOG_PATHS.write_text(
        "// Generated from assets/sfx/catalog.json; do not edit by hand.\n"
        "const Map<String, String> djSfxAssetPaths = {\n"
        + dart_entries + "\n" + dart_aliases + "\n"
        "};\n"
        "const Map<String, int> djSfxAssetDurationsMs = {\n"
        + dart_duration_entries + "\n" + dart_duration_aliases + "\n"
        "};\n"
        f'const String djSfxWhooshAssetPath = "{aliases["whoosh"]}";\n'
        f'const String djSfxImpactAssetPath = "{aliases["impact"]}";\n'
        f'const String djSfxRewindAssetPath = "{aliases["rewind"]}";\n',
        encoding="utf-8",
    )

    # Move the source archives out of Flutter's bundled asset directory and
    # delete the six retired generic samples only after catalogue generation.
    SOURCE_ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    for archive in archives:
        retained = SOURCE_ARCHIVE_DIR / archive.name
        if archive.resolve() != retained.resolve():
            shutil.move(str(archive), str(retained))
    for name in LEGACY_ASSETS:
        legacy = ASSET_ROOT / name
        if legacy.exists():
            legacy.unlink()

    print(
        f"Imported {len(unique)} unique PCM24 SFX assets; "
        f"removed {len(records) - len(unique)} exact duplicates and "
        f"{len(LEGACY_ASSETS)} legacy generic samples."
    )
    print(f"Manifest: {MANIFEST.relative_to(ROOT)}")
    print(f"Source archives retained outside Flutter assets: {SOURCE_ARCHIVE_DIR.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
