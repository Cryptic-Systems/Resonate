#!/usr/bin/env python3
"""Safely inventory repository DJ SFX 7z archives for the CI audit artifact."""
from __future__ import annotations
import csv, hashlib, json, os, re, subprocess, sys, tempfile
from collections import defaultdict
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE_DIR = ROOT / "assets" / "sfx"
SOURCE_ARCHIVE_DIR = ROOT / "tools" / "source_archives" / "dj_sfx"
OUTPUT = Path(os.environ.get("SFX_AUDIT_OUTPUT", "build/sfx-audit"))
MAX_MEMBER_BYTES = 100 * 1024 * 1024
MAX_TOTAL_BYTES = 2 * 1024 * 1024 * 1024
AUDIO_EXTENSIONS = {".wav", ".wave", ".mp3", ".aiff", ".aif", ".flac", ".ogg", ".opus", ".m4a", ".aac", ".wma"}

def run(args):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

def parse_listing(text):
    entries, current = [], {}
    for line in text.splitlines():
        if not line.strip():
            if current.get("Path"): entries.append(current)
            current = {}
        elif " = " in line:
            key, value = line.split(" = ", 1)
            current[key] = value
    if current.get("Path"): entries.append(current)
    return entries

def safe_member_path(raw):
    normalized = raw.replace("\\", "/")
    path = PurePosixPath(normalized)
    if path.is_absolute() or re.match(r"^[A-Za-z]:", normalized) or any(p in ("", ".", "..") for p in path.parts):
        raise ValueError(f"Unsafe archive path: {raw!r}")
    return path

def probe(path):
    result = run(["ffprobe", "-v", "error", "-show_entries",
      "format=format_name,duration,size:stream=codec_type,codec_name,sample_rate,channels,bits_per_sample,bits_per_raw_sample",
      "-of", "json", str(path)])
    data = json.loads(result.stdout)
    fmt = data.get("format", {})
    audio = [s for s in data.get("streams", []) if s.get("codec_type") == "audio"]
    if not audio: raise ValueError("No audio stream found")
    return {"container": fmt.get("format_name"),
      "duration_seconds": float(fmt["duration"]) if fmt.get("duration") else None,
      "format_size_bytes": int(fmt["size"]) if fmt.get("size") else path.stat().st_size,
      "streams": [{"codec": s.get("codec_name"),
        "sample_rate": int(s["sample_rate"]) if s.get("sample_rate") else None,
        "channels": int(s["channels"]) if s.get("channels") else None,
        "bits_per_sample": s.get("bits_per_sample") or s.get("bits_per_raw_sample")} for s in audio]}

def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    retained_archives = sorted(SOURCE_ARCHIVE_DIR.glob("*.7z"))
    archives = retained_archives or sorted(ARCHIVE_DIR.glob("*.7z"))
    if len(archives) != 3:
        raise SystemExit(f"Expected three uploaded 7z archives; found {len(archives)}")
    records, errors, hashes = [], [], defaultdict(list)
    total_uncompressed = total_audio = 0
    with tempfile.TemporaryDirectory(prefix="resonate-sfx-audit-") as temp:
        temp_root = Path(temp)
        for archive in archives:
            print(f"Checking {archive.name} ({archive.stat().st_size} bytes)")
            run(["7z", "t", "-y", str(archive)])
            entries = parse_listing(run(["7z", "l", "-slt", str(archive)]).stdout)
            archive_bad = False
            for entry in entries:
                raw = entry.get("Path", "")
                if raw == str(archive): continue
                try:
                    safe_member_path(raw)
                    if "L" in entry.get("Attributes", ""): raise ValueError(f"Symbolic link not accepted: {raw}")
                    size = int(entry.get("Size", "0"))
                    if size < 0 or size > MAX_MEMBER_BYTES: raise ValueError(f"Member exceeds 100 MiB: {raw} ({size})")
                    total_uncompressed += size
                    if total_uncompressed > MAX_TOTAL_BYTES: raise ValueError("Archive expansion exceeds 2 GiB")
                except (ValueError, TypeError) as exc:
                    errors.append(f"{archive.name}: {exc}")
                    archive_bad = True
            if archive_bad: continue
            destination = temp_root / archive.stem
            destination.mkdir()
            subprocess.run(["7z", "x", "-y", f"-o{destination}", str(archive)], check=True)
            for file in sorted(p for p in destination.rglob("*") if p.is_file() and p.suffix.lower() in AUDIO_EXTENSIONS):
                total_audio += 1
                digest = hashlib.sha256(file.read_bytes()).hexdigest()
                relative = file.relative_to(destination).as_posix()
                hashes[digest].append(f"{archive.name}:{relative}")
                record = {"archive": archive.name, "path": relative, "size_bytes": file.stat().st_size,
                          "sha256": digest, "extension": file.suffix.lower()}
                try:
                    record["audio"] = probe(file)
                    record["valid_audio"] = True
                except (subprocess.CalledProcessError, ValueError, KeyError, json.JSONDecodeError) as exc:
                    record["valid_audio"] = False
                    record["validation_error"] = str(exc)
                    errors.append(f"{archive.name}:{relative}: invalid audio: {exc}")
                records.append(record)
    duplicates = [locations for locations in hashes.values() if len(locations) > 1]
    report = {"schema_version": 1, "archives": [{"name": p.name, "size_bytes": p.stat().st_size} for p in archives],
      "archive_count": len(archives), "audio_file_count": total_audio,
      "valid_audio_file_count": sum(r.get("valid_audio", False) for r in records),
      "invalid_audio_file_count": sum(not r.get("valid_audio", False) for r in records),
      "total_uncompressed_member_bytes": total_uncompressed,
      "duplicate_content_groups": duplicates, "errors": errors, "files": records}
    (OUTPUT / "sfx_inventory.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    fields = ["archive", "path", "size_bytes", "sha256", "extension", "valid_audio", "duration_seconds", "container", "codec", "sample_rate", "channels", "bits_per_sample", "validation_error"]
    with (OUTPUT / "sfx_inventory.csv").open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields); writer.writeheader()
        for r in records:
            a = r.get("audio", {}); s = a.get("streams", [{}])[0] if a else {}
            writer.writerow({"archive": r.get("archive"), "path": r.get("path"), "size_bytes": r.get("size_bytes"),
              "sha256": r.get("sha256"), "extension": r.get("extension"), "valid_audio": r.get("valid_audio"),
              "duration_seconds": a.get("duration_seconds"), "container": a.get("container"), "codec": s.get("codec"),
              "sample_rate": s.get("sample_rate"), "channels": s.get("channels"), "bits_per_sample": s.get("bits_per_sample"),
              "validation_error": r.get("validation_error")})
    print(f"Audio files: {total_audio}; valid: {report['valid_audio_file_count']}; invalid: {report['invalid_audio_file_count']}")
    print(f"Exact duplicate groups: {len(duplicates)}")
    if errors:
        for error in errors: print(f"ERROR: {error}")
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
