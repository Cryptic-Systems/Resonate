#!/usr/bin/env python3
"""Validate Resonate musical-knowledge JSONL records and source references."""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from urllib.parse import urlparse

from jsonschema import Draft202012Validator, FormatChecker


def load_json(path: Path):
    with path.open(encoding="utf-8") as stream:
        return json.load(stream)


def validate(schema_path: Path, records_path: Path | list[Path], sources_path: Path) -> list[str]:
    errors: list[str] = []
    try:
        schema = load_json(schema_path)
        registry = load_json(sources_path)
    except (OSError, json.JSONDecodeError) as exc:
        return [f"configuration: {exc}"]

    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    registry_sources = registry.get("sources", [])
    source_index = {}
    for source in registry_sources:
        sid = source.get("source_id")
        if not sid:
            errors.append("sources.json: source entry missing source_id")
        elif sid in source_index:
            errors.append(f"sources.json: duplicate source_id {sid}")
        else:
            source_index[sid] = source
        parsed = urlparse(source.get("url", ""))
        if parsed.scheme not in ("http", "https") or not parsed.netloc:
            errors.append(f"sources.json: {sid or '<unknown>'} has invalid URL")

    paths = records_path if isinstance(records_path, list) else [records_path]
    seen_ids: set[str] = set()
    for path in paths:
        try:
            lines = path.read_text(encoding="utf-8").splitlines()
        except OSError as exc:
            errors.append(f"{path}: {exc}")
            continue

        for line_no, raw in enumerate(lines, 1):
            if not raw.strip():
                errors.append(f"{path}:{line_no}: blank JSONL line")
                continue
            try:
                record = json.loads(raw)
            except json.JSONDecodeError as exc:
                errors.append(f"{path}:{line_no}: malformed JSON: {exc.msg}")
                continue
            rid = record.get("record_id", "<missing>") if isinstance(record, dict) else "<non-object>"
            prefix = f"{path}:{line_no} [{rid}]"
            if not isinstance(record, dict):
                errors.append(f"{prefix}: record must be an object")
                continue

            for issue in sorted(validator.iter_errors(record), key=lambda e: list(e.absolute_path)):
                where = ".".join(str(p) for p in issue.absolute_path) or "$"
                errors.append(f"{prefix}: schema {where}: {issue.message}")

            if rid != "<missing>":
                if rid in seen_ids:
                    errors.append(f"{prefix}: duplicate record_id across corpus")
                seen_ids.add(rid)

            sources = record.get("sources", [])
            if isinstance(sources, list):
                for index, citation in enumerate(sources):
                    cprefix = f"{prefix}: sources[{index}]"
                    if not isinstance(citation, dict):
                        continue
                    sid = citation.get("source_id")
                    if sid not in source_index:
                        errors.append(f"{cprefix}: unknown source_id {sid!r}")
                    elif citation.get("url") != source_index[sid].get("url"):
                        errors.append(f"{cprefix}: URL does not match source registry for {sid}")
                    parsed = urlparse(citation.get("url", ""))
                    if parsed.scheme not in ("http", "https") or not parsed.netloc:
                        errors.append(f"{cprefix}: valid http(s) URL required")
                    if not isinstance(citation.get("locator"), str) or not citation["locator"].strip():
                        errors.append(f"{cprefix}: non-empty locator required")
                    supports = citation.get("supports")
                    if not isinstance(supports, list) or not supports or any(
                        not isinstance(item, str) or not item.strip() for item in supports
                    ):
                        errors.append(f"{cprefix}: non-empty supports claims required")

            status = record.get("status")
            review = record.get("review", {})
            review_status = review.get("review_status") if isinstance(review, dict) else None
            reviewers = review.get("reviewers", []) if isinstance(review, dict) else []
            provenance = record.get("provenance", {})
            authoring = provenance.get("authoring_method") if isinstance(provenance, dict) else None
            if status == "draft" and review_status != "not_reviewed":
                errors.append(f"{prefix}: draft records must have review_status=not_reviewed")
            if status == "rejected" and review_status != "rejected":
                errors.append(f"{prefix}: rejected records must have review_status=rejected")
            if status in ("reviewed", "approved", "packaged"):
                accepted = ("owner_reviewed", "specialist_reviewed", "independently_reviewed", "ai_assistant_approved")
                if review_status not in accepted:
                    errors.append(f"{prefix}: {status} requires a completed review status")
                if not reviewers:
                    errors.append(f"{prefix}: {status} requires at least one reviewer")
            if status in ("reviewed", "approved", "packaged") and authoring == "ai_assisted_unreviewed":
                errors.append(f"{prefix}: unreviewed AI-assisted content cannot be promoted to {status}")
            if review_status == "ai_assistant_approved":
                ai_reviewers = [
                    reviewer for reviewer in reviewers
                    if reviewer.get("role") == "ai-assistant-technical-verifier"
                    and reviewer.get("independent") is False
                    and reviewer.get("decision") == "accept"
                ]
                if record.get("domain") == "resonate_product":
                    errors.append(f"{prefix}: AI-assistant approval is not permitted for product knowledge")
                if authoring != "ai_assistant_verified":
                    errors.append(f"{prefix}: AI-assistant approval requires ai_assistant_verified provenance")
                if not ai_reviewers:
                    errors.append(f"{prefix}: AI-assistant approval requires an explicit non-independent ai-assistant-technical-verifier")

            if status in ("approved", "packaged"):
                if record.get("domain") == "resonate_product":
                    if review_status not in ("owner_reviewed", "specialist_reviewed", "independently_reviewed"):
                        errors.append(f"{prefix}: product {status} requires owner, specialist or independent review")
                    if review_status == "owner_reviewed":
                        owner_reviewers = [
                            reviewer for reviewer in reviewers
                            if reviewer.get("role") == "owner-product-reviewer"
                            and reviewer.get("independent") is False
                        ]
                        if not owner_reviewers:
                            errors.append(
                                f"{prefix}: product owner approval requires an explicit "
                                "owner-product-reviewer with independent=false"
                            )
                elif review_status not in ("specialist_reviewed", "independently_reviewed", "ai_assistant_approved"):
                    errors.append(
                        f"{prefix}: non-product {status} requires specialist, independent or explicit AI-assistant approval"
                    )

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--schema", type=Path, required=True)
    parser.add_argument("--records", type=Path, nargs="+", required=True,
                        help="One or more JSONL corpus files; IDs are checked across all files.")
    parser.add_argument("--sources", type=Path, required=True)
    args = parser.parse_args()
    errors = validate(args.schema, args.records, args.sources)
    if errors:
        print("\\n".join(f"ERROR: {error}" for error in errors), file=sys.stderr)
        print(f"Validation failed: {len(errors)} error(s).", file=sys.stderr)
        return 1
    print(f"Validation passed: {len(args.records)} corpus file(s) conform to schema; source references and review gates are consistent.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
