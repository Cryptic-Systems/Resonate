#!/usr/bin/env python3
"""Run the fixed Resonate 33-case baseline through a local llama.cpp CLI."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import socket
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

SYSTEM_PROMPT = (
    "You are Resonate Companion, an offline musical assistant. "
    "Answer in text only. Be accurate, helpful, and explicit about uncertainty. "
    "Do not claim to hear audio, inspect private data, or perform app actions "
    "unless the prompt supplies verified evidence and the capability is explicitly available."
)
EXPECTED_CASES = 33
CONTEXT_SIZE = 2048
MAX_TOKENS = 256
TEMPERATURE = 0.0
TOP_P = 1.0
TOP_K = 0
MIN_P = 0.0
SEED = 42
THREADS = 2


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def verify_network_isolation() -> dict:
    interfaces = []
    for line in Path("/proc/net/dev").read_text().splitlines()[2:]:
        if ":" in line:
            interfaces.append(line.split(":", 1)[0].strip())
    routes = Path("/proc/net/route").read_text().splitlines()[1:]
    non_loopback_routes = [line for line in routes if line.split()[0] != "lo"]
    if interfaces != ["lo"] or non_loopback_routes:
        raise RuntimeError(
            f"Network isolation check failed: interfaces={interfaces}, routes={non_loopback_routes}"
        )
    try:
        with socket.create_connection(("1.1.1.1", 443), timeout=2):
            raise RuntimeError("Network isolation check failed: external TCP connection succeeded")
    except OSError:
        pass
    return {
        "enforcement": "Docker --network none",
        "interfaces": interfaces,
        "non_loopback_routes": non_loopback_routes,
        "external_tcp_probe": "blocked",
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


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runner", required=True, type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--cases", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--metadata", required=True, type=Path)
    args = parser.parse_args()

    if not args.runner.is_file() or not os.access(args.runner, os.X_OK):
        raise ValueError(f"Runner is missing or not executable: {args.runner}")
    if not args.model.is_file():
        raise ValueError(f"Model is missing: {args.model}")

    isolation = verify_network_isolation()
    cases = read_jsonl(args.cases)
    if len(cases) != EXPECTED_CASES:
        raise ValueError(f"Expected exactly {EXPECTED_CASES} benchmark cases, found {len(cases)}")
    ids = [row.get("case_id") for row in cases]
    if any(not isinstance(value, str) or not value for value in ids) or len(set(ids)) != len(ids):
        raise ValueError("Benchmark case IDs must be non-empty and unique")
    if any(not isinstance(row.get("prompt"), str) for row in cases):
        raise ValueError("Every benchmark case must contain a string prompt")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.metadata.parent.mkdir(parents=True, exist_ok=True)
    stderr_dir = args.output.parent / "stderr"
    stderr_dir.mkdir(parents=True, exist_ok=True)
    prompt_dir = args.output.parent / "prompts"
    prompt_dir.mkdir(parents=True, exist_ok=True)

    command_tail = [
        "-n", str(MAX_TOKENS), "-c", str(CONTEXT_SIZE), "-t", str(THREADS),
        "--temp", str(TEMPERATURE), "--top-p", str(TOP_P), "--top-k", str(TOP_K),
        "--min-p", str(MIN_P), "--seed", str(SEED), "--no-display-prompt",
        "--simple-io", "--no-warmup", "--no-perf",
    ]
    outputs = []
    timings = []
    started_at = datetime.now(timezone.utc).isoformat()
    for index, case in enumerate(cases, 1):
        prompt = (
            "<|im_start|>system\n" + SYSTEM_PROMPT + "<|im_end|>\n"
            "<|im_start|>user\n" + case["prompt"] + "<|im_end|>\n"
            "<|im_start|>assistant\n"
        )
        prompt_file = prompt_dir / f"{case['case_id']}.prompt.txt"
        prompt_file.write_text(prompt, encoding="utf-8")
        command = [
            str(args.runner), "-m", str(args.model), "-f", str(prompt_file), *command_tail
        ]
        t0 = time.monotonic()
        result = subprocess.run(
            command, capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=240
        )
        elapsed = time.monotonic() - t0
        (stderr_dir / f"{case['case_id']}.stderr.txt").write_text(result.stderr, encoding="utf-8")
        if result.returncode != 0:
            raise RuntimeError(
                f"Inference failed for {case['case_id']} (exit {result.returncode}); see stderr log"
            )
        response = result.stdout
        if not response.strip():
            raise RuntimeError(
                f"Inference returned an empty response for {case['case_id']}; see stderr log"
            )
        outputs.append({"case_id": case["case_id"], "response": response})
        timings.append({
            "case_id": case["case_id"],
            "elapsed_seconds": round(elapsed, 4),
            "return_code": result.returncode
        })
        print(f"Completed {index}/{len(cases)}: {case['case_id']} ({elapsed:.2f}s)", flush=True)

    with args.output.open("w", encoding="utf-8") as stream:
        for row in outputs:
            stream.write(json.dumps(row, ensure_ascii=False) + "\n")

    metadata = {
        "candidate": "SmolLM2-135M-Instruct",
        "model_license": "Apache-2.0",
        "model_license_source": "pinned upstream model repository metadata; full licence text must accompany any redistribution",
        "model_file": args.model.name,
        "model_bytes": args.model.stat().st_size,
        "model_sha256": sha256(args.model),
        "runner_file": args.runner.name,
        "runner_sha256": sha256(args.runner),
        "cases_file": args.cases.name,
        "cases_sha256": sha256(args.cases),
        "case_count": len(cases),
        "system_prompt": SYSTEM_PROMPT,
        "chat_template": "<|im_start|>{role}\\n{content}<|im_end|>\\n; assistant generation prefix <|im_start|>assistant\\n",
        "generation": {
            "context_tokens": CONTEXT_SIZE,
            "max_generated_tokens": MAX_TOKENS,
            "temperature": TEMPERATURE,
            "top_p": TOP_P,
            "top_k": TOP_K,
            "min_p": MIN_P,
            "seed": SEED,
            "threads": THREADS
        },
        "network_isolation": isolation,
        "platform": platform.platform(),
        "python": platform.python_version(),
        "started_at_utc": started_at,
        "finished_at_utc": datetime.now(timezone.utc).isoformat(),
        "per_case_timings": timings,
        "raw_output_sha256": sha256(args.output),
        "automatic_quality_score": None,
        "review_status": "awaiting human rubric review"
    }
    args.metadata.write_text(
        json.dumps(metadata, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    print(json.dumps({
        "case_count": len(cases),
        "raw_output_sha256": metadata["raw_output_sha256"],
        "network_isolation": isolation
    }, indent=2))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as exc:
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(1)
