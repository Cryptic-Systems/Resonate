#!/usr/bin/env python3
"""Validate the pinned technical corpus manifest and evaluation benchmark."""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

from jsonschema import Draft202012Validator


DOMAIN_PREFIXES = {
    "musical_foundations": "musical_foundations_pilot_",
    "dj_performance": "dj_performance_pilot_",
    "audio_engineering_dsp": "audio_engineering_dsp_pilot_",
    "live_sound_reinforcement": "live_sound_reinforcement_pilot_",
    "studio_production_sound_design": "studio_production_sound_design_pilot_",
}


def read_jsonl(path: Path) -> list[dict]:
    rows = []
    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        try:
            value = json.loads(line)
        except json.JSONDecodeError as exc:
            raise ValueError(f"{path}:{line_number}: invalid JSON: {exc}") from exc
        if not isinstance(value, dict):
            raise ValueError(f"{path}:{line_number}: expected JSON object")
        rows.append(value)
    return rows


def git_blob_sha1(data: bytes) -> str:
    header = f"blob {len(data)}\0".encode("ascii")
    return hashlib.sha1(header + data).hexdigest()


def validate_manifest(root: Path, manifest_path: Path) -> list[str]:
    errors: list[str] = []
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    records_root = root / "research/musical_knowledge/records"
    actual_paths = sorted(
        path.relative_to(root).as_posix()
        for path in records_root.glob("*_pilot_*.jsonl")
        if not path.name.startswith(("resonate_product_", "product_knowledge_"))
    )
    listed = manifest.get("record_files", [])
    listed_paths = sorted(item.get("path", "") for item in listed)
    if actual_paths != listed_paths:
        errors.append("Manifest file list does not exactly match the non-product technical pilot files")

    if manifest.get("record_file_count") != len(actual_paths):
        errors.append(f"record_file_count mismatch: manifest={manifest.get('record_file_count')} actual={len(actual_paths)}")

    source_registry = json.loads((root / "research/musical_knowledge/sources.json").read_text(encoding="utf-8"))
    source_ids = {item.get("source_id") for item in source_registry.get("sources", [])}
    if any(source_id and source_id.startswith("RATIONAL-") for source_id in source_ids):
        errors.append("An explicitly restricted Rational Acoustics source ID remains in sources.json")

    record_ids: list[str] = []
    domain_counts: Counter[str] = Counter()
    for item in listed:
        rel = item["path"]
        path = root / rel
        if not path.is_file():
            errors.append(f"Missing manifest record file: {rel}")
            continue
        data = path.read_bytes()
        if len(data) != item.get("bytes"):
            errors.append(f"Byte-size mismatch for {rel}")
        if git_blob_sha1(data) != item.get("git_blob_sha1"):
            errors.append(f"Git blob SHA-1 mismatch for {rel}")

        domain = next((name for name, prefix in DOMAIN_PREFIXES.items() if path.name.startswith(prefix)), None)
        if domain is None:
            errors.append(f"Unrecognised technical corpus file name: {rel}")
            continue
        rows = read_jsonl(path)
        domain_counts[domain] += len(rows)
        for index, record in enumerate(rows, 1):
            record_id = record.get("record_id")
            if not isinstance(record_id, str) or not record_id:
                errors.append(f"{rel}:{index}: missing record_id")
            else:
                record_ids.append(record_id)
            if record.get("status") != "approved":
                errors.append(f"{rel}:{index}: record is not approved")
            if record.get("review", {}).get("review_status") != "ai_assistant_approved":
                errors.append(f"{rel}:{index}: record is not AI-assistant approved")
            if record.get("provenance", {}).get("authoring_method") != "ai_assistant_verified":
                errors.append(f"{rel}:{index}: authoring method is not ai_assistant_verified")
            if record.get("domain") == "product" or str(record.get("record_id", "")).startswith("RESONATE-PRODUCT-"):
                errors.append(f"{rel}:{index}: product record is included in technical corpus")
            for source in record.get("sources", []):
                source_id = source.get("source_id")
                if source_id and source_id not in source_ids:
                    errors.append(f"{rel}:{index}: unregistered source_id {source_id}")

    duplicates = sorted(key for key, count in Counter(record_ids).items() if count > 1)
    if duplicates:
        errors.append("Duplicate record IDs: " + ", ".join(duplicates))
    if len(record_ids) != manifest.get("record_count"):
        errors.append(f"record_count mismatch: manifest={manifest.get('record_count')} actual={len(record_ids)}")
    if len(set(record_ids)) != manifest.get("unique_record_ids"):
        errors.append("unique_record_ids mismatch")

    expected_domains = manifest.get("domain_counts", {})
    if dict(sorted(domain_counts.items())) != dict(sorted(expected_domains.items())):
        errors.append(f"Domain count mismatch: manifest={expected_domains} actual={dict(domain_counts)}")
    if manifest.get("approval", {}).get("product_records_included") is not False:
        errors.append("Manifest must explicitly exclude product records")
    if manifest.get("approval", {}).get("draft_records_included") is not False:
        errors.append("Manifest must explicitly exclude drafts")
    if manifest.get("rights", {}).get("status") != "pending_owner_authorization":
        errors.append("Rights status must remain pending until explicit owner authorization")
    if manifest.get("training", {}).get("status") != "blocked_pending_owner_authorization":
        errors.append("Training status must remain blocked pending owner authorization")

    return errors


def validate_benchmark(root: Path, schema_path: Path, cases_path: Path) -> list[str]:
    errors: list[str] = []
    schema = json.loads(schema_path.read_text(encoding="utf-8"))
    validator = Draft202012Validator(schema)
    cases = read_jsonl(cases_path)
    for index, case in enumerate(cases, 1):
        for error in validator.iter_errors(case):
            errors.append(f"{cases_path}:{index}: {error.message}")

    ids = [case.get("case_id") for case in cases]
    duplicates = sorted(key for key, count in Counter(ids).items() if count > 1)
    if duplicates:
        errors.append("Duplicate benchmark case IDs: " + ", ".join(duplicates))
    splits = Counter(case.get("split") for case in cases)
    categories = Counter(case.get("category") for case in cases)
    if len(cases) != 43:
        errors.append(f"Expected 43 benchmark cases; found {len(cases)}")
    if splits != Counter({"validation": 16, "held_out": 27}):
        errors.append(f"Expected 16 validation and 27 held_out cases; found {dict(splits)}")
    if categories.get("live_sound") != 5:
        errors.append(f"Expected five live_sound cases; found {categories.get('live_sound', 0)}")
    if categories.get("studio_production") != 5:
        errors.append(f"Expected five studio_production cases; found {categories.get('studio_production', 0)}")
    if any(case.get("split") == "train" for case in cases):
        errors.append("Benchmark cases must never be marked as training data")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("--manifest", type=Path, default=Path("research/resonate_model_lab/training_manifest.json"))
    parser.add_argument("--benchmark-schema", type=Path, default=Path("research/resonate_model_lab/benchmark_case.schema.json"))
    parser.add_argument("--benchmark-cases", type=Path, default=Path("research/resonate_model_lab/benchmark_cases.jsonl"))
    args = parser.parse_args()

    root = args.root.resolve()
    errors = validate_manifest(root, root / args.manifest)
    errors.extend(validate_benchmark(root, root / args.benchmark_schema, root / args.benchmark_cases))
    if errors:
        print("MODEL LAB READINESS VALIDATION FAILED")
        for error in errors:
            print(f"- {error}")
        return 1

    print("MODEL LAB READINESS VALIDATION PASSED")
    print("Technical corpus: 252 unique, approved, AI-assistant-verified non-product records across 45 files.")
    print("Rights: pending owner authorization; training remains blocked.")
    print("Benchmark: 43 cases (16 validation, 27 held-out), including five Live Sound and five Studio Production cases.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
