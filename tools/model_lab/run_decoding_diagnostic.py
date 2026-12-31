#!/usr/bin/env python3
"""Run validation-only decoding diagnostics without touching held-out cases."""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from run_offline_baseline import (
    SYSTEM_PROMPT, TEMPERATURE, TOP_P, TOP_K, MIN_P, SEED, THREADS,
    read_jsonl, sha256, verify_network_isolation,
)

EXPECTED_VALIDATION_CASES = 12
CONDITIONS = (
    {"name": "repeat_penalty_1_1", "max_tokens": 256, "repeat_penalty": 1.1},
    {"name": "extended_budget_512", "max_tokens": 512, "repeat_penalty": 1.0},
)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runner", required=True, type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--cases", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--metadata", required=True, type=Path)
    args = parser.parse_args()

    if not args.runner.is_file() or not args.runner.stat().st_mode & 0o111:
        raise ValueError(f"Runner is missing or not executable: {args.runner}")
    if not args.model.is_file():
        raise ValueError(f"Model is missing: {args.model}")

    isolation = verify_network_isolation()
    all_cases = read_jsonl(args.cases)
    cases = [row for row in all_cases if row.get("split") == "validation"]
    held_out = [row for row in all_cases if row.get("split") == "held_out"]
    if len(cases) != EXPECTED_VALIDATION_CASES:
        raise ValueError(
            f"Expected exactly {EXPECTED_VALIDATION_CASES} validation cases, found {len(cases)}"
        )
    if len(held_out) != 21:
        raise ValueError(f"Expected 21 held-out cases to remain excluded, found {len(held_out)}")
    ids = [row.get("case_id") for row in cases]
    if len(set(ids)) != len(ids) or any(not isinstance(value, str) or not value for value in ids):
        raise ValueError("Validation case IDs must be non-empty and unique")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    prompt_dir = args.output.parent / "prompts"
    stderr_dir = args.output.parent / "stderr"
    prompt_dir.mkdir(parents=True, exist_ok=True)
    stderr_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    timings = []
    started_at = datetime.now(timezone.utc).isoformat()
    for condition in CONDITIONS:
        for index, case in enumerate(cases, 1):
            prompt = (
                "<|im_start|>system\n" + SYSTEM_PROMPT + "<|im_end|>\n"
                "<|im_start|>user\n" + case["prompt"] + "<|im_end|>\n"
                "<|im_start|>assistant\n"
            )
            stem = f"{condition['name']}__{case['case_id']}"
            prompt_file = prompt_dir / f"{stem}.prompt.txt"
            prompt_file.write_text(prompt, encoding="utf-8")
            command = [
                str(args.runner), "-m", str(args.model), "-f", str(prompt_file),
                "-n", str(condition["max_tokens"]), "-c", "2048", "-t", str(THREADS),
                "--temp", str(TEMPERATURE), "--top-p", str(TOP_P), "--top-k", str(TOP_K),
                "--min-p", str(MIN_P), "--seed", str(SEED),
                "--repeat-last-n", "64", "--repeat-penalty", str(condition["repeat_penalty"]),
                "--no-display-prompt", "--simple-io", "--no-warmup", "--no-perf",
            ]
            t0 = time.monotonic()
            result = subprocess.run(
                command, capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=300
            )
            elapsed = time.monotonic() - t0
            (stderr_dir / f"{stem}.stderr.txt").write_text(result.stderr, encoding="utf-8")
            if result.returncode != 0:
                raise RuntimeError(
                    f"Inference failed for {stem} (exit {result.returncode}); see stderr log"
                )
            if not result.stdout.strip():
                raise RuntimeError(f"Inference returned an empty response for {stem}")
            rows.append({
                "case_id": case["case_id"],
                "condition": condition["name"],
                "response": result.stdout,
            })
            timings.append({
                "case_id": case["case_id"],
                "condition": condition["name"],
                "elapsed_seconds": round(elapsed, 4),
                "return_code": result.returncode,
            })
            print(
                f"Completed {index}/{len(cases)} for {condition['name']}: "
                f"{case['case_id']} ({elapsed:.2f}s)",
                flush=True,
            )

    with args.output.open("w", encoding="utf-8") as stream:
        for row in rows:
            stream.write(json.dumps(row, ensure_ascii=False) + "\n")

    metadata = {
        "purpose": "validation-only decoding sensitivity diagnostic",
        "candidate": "SmolLM2-135M-Instruct",
        "model_file": args.model.name,
        "model_bytes": args.model.stat().st_size,
        "model_sha256": sha256(args.model),
        "runner_file": args.runner.name,
        "runner_sha256": sha256(args.runner),
        "cases_file": args.cases.name,
        "cases_sha256": sha256(args.cases),
        "validation_case_count": len(cases),
        "held_out_case_count_excluded": len(held_out),
        "system_prompt": SYSTEM_PROMPT,
        "context_tokens": 2048,
        "temperature": TEMPERATURE,
        "top_p": TOP_P,
        "top_k": TOP_K,
        "min_p": MIN_P,
        "seed": SEED,
        "threads": THREADS,
        "conditions": list(CONDITIONS),
        "network_isolation": isolation,
        "started_at_utc": started_at,
        "finished_at_utc": datetime.now(timezone.utc).isoformat(),
        "per_case_timings": timings,
        "raw_output_sha256": sha256(args.output),
        "automatic_quality_score": None,
        "review_status": "awaiting rubric review; diagnostic is not a candidate promotion gate",
    }
    args.metadata.write_text(
        json.dumps(metadata, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as exc:
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(1)
