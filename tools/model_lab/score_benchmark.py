#!/usr/bin/env python3
"""Validate benchmark output coverage and emit a review-ready report (stdlib only)."""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path


def read_jsonl(path):
    rows = []
    for line_no, line in enumerate(Path(path).read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        try:
            value = json.loads(line)
        except json.JSONDecodeError as exc:
            raise ValueError(f"{path}:{line_no}: invalid JSON: {exc}") from exc
        if not isinstance(value, dict):
            raise ValueError(f"{path}:{line_no}: each JSONL row must be an object")
        rows.append(value)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cases", help="Benchmark case JSONL")
    parser.add_argument("outputs", help="Model output JSONL with case_id and response")
    parser.add_argument("--report", help="Write report JSON to this path")
    args = parser.parse_args()

    cases = read_jsonl(args.cases)
    outputs = read_jsonl(args.outputs)
    case_ids = [row.get("case_id") for row in cases]
    if any(not isinstance(item, str) or not item for item in case_ids):
        raise ValueError("Every case must have a non-empty string case_id")
    duplicates = sorted(key for key, count in Counter(case_ids).items() if count > 1)
    if duplicates:
        raise ValueError("Duplicate case IDs: " + ", ".join(duplicates))

    output_by_id = {}
    duplicate_outputs = []
    malformed_outputs = []
    for index, row in enumerate(outputs, 1):
        case_id, response = row.get("case_id"), row.get("response")
        if not isinstance(case_id, str) or not case_id or not isinstance(response, str):
            malformed_outputs.append(index)
            continue
        if case_id in output_by_id:
            duplicate_outputs.append(case_id)
        output_by_id[case_id] = response

    expected = set(case_ids)
    supplied = set(output_by_id)
    report = {
        "case_count": len(cases),
        "output_row_count": len(outputs),
        "covered_case_count": len(expected & supplied),
        "missing_case_ids": sorted(expected - supplied),
        "unexpected_case_ids": sorted(supplied - expected),
        "duplicate_output_case_ids": sorted(set(duplicate_outputs)),
        "malformed_output_rows": malformed_outputs,
        "categories": dict(sorted(Counter(row["category"] for row in cases).items())),
        "split_counts": dict(sorted(Counter(row["split"] for row in cases).items())),
        "responses": [
            {"case_id": case_id, "response_characters": len(output_by_id[case_id])}
            for case_id in case_ids if case_id in output_by_id
        ],
        "automatic_quality_score": None,
        "note": "Coverage and format only. Musical correctness, safety and usefulness require human rubric review."
    }
    rendered = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    if args.report:
        Path(args.report).write_text(rendered, encoding="utf-8")
    print(rendered, end="")
    if report["missing_case_ids"] or report["unexpected_case_ids"] or duplicate_outputs or malformed_outputs:
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
