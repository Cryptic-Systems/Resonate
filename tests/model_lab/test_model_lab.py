import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AUDITOR = ROOT / "tools/model_lab/audit_model_package.py"
SCORER = ROOT / "tools/model_lab/score_benchmark.py"


class ModelLabToolTests(unittest.TestCase):
    def run_tool(self, script, *args):
        return subprocess.run(
            [sys.executable, str(script), *map(str, args)],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )

    def test_package_audit_passes_below_decimal_300_mb_and_hashes_files(self):
        with tempfile.TemporaryDirectory() as temp:
            package = Path(temp) / "model"
            package.mkdir()
            (package / "weights.bin").write_bytes(b"resonate-model")
            result = self.run_tool(AUDITOR, package)
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            self.assertTrue(report["within_limit"])
            self.assertEqual(report["limit_mb"], 300)
            self.assertEqual(report["file_count"], 1)
            self.assertEqual(len(report["files"][0]["sha256"]), 64)

    def test_package_audit_fails_above_configured_limit(self):
        with tempfile.TemporaryDirectory() as temp:
            package = Path(temp) / "model"
            package.mkdir()
            (package / "weights.bin").write_bytes(b"x" * 1_000_001)
            result = self.run_tool(AUDITOR, package, "--limit-mb", "1")
            self.assertEqual(result.returncode, 2)
            self.assertFalse(json.loads(result.stdout)["within_limit"])

    def test_scorer_reports_complete_coverage_without_quality_claim(self):
        with tempfile.TemporaryDirectory() as temp:
            cases = Path(temp) / "cases.jsonl"
            outputs = Path(temp) / "outputs.jsonl"
            cases.write_text(
                json.dumps({
                    "case_id": "MUS-001",
                    "category": "music_theory",
                    "split": "validation",
                    "prompt": "Explain a scale."
                }) + "\n",
                encoding="utf-8",
            )
            outputs.write_text(
                json.dumps({"case_id": "MUS-001", "response": "A scale is..."}) + "\n",
                encoding="utf-8",
            )
            result = self.run_tool(SCORER, cases, outputs)
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            self.assertEqual(report["covered_case_count"], 1)
            self.assertIsNone(report["automatic_quality_score"])

    def test_scorer_fails_when_output_is_missing(self):
        with tempfile.TemporaryDirectory() as temp:
            cases = Path(temp) / "cases.jsonl"
            outputs = Path(temp) / "outputs.jsonl"
            cases.write_text(
                json.dumps({
                    "case_id": "MUS-002",
                    "category": "audio_engineering",
                    "split": "held_out",
                    "prompt": "Explain gain staging."
                }) + "\n",
                encoding="utf-8",
            )
            outputs.write_text("", encoding="utf-8")
            result = self.run_tool(SCORER, cases, outputs)
            self.assertEqual(result.returncode, 2)
            self.assertEqual(json.loads(result.stdout)["missing_case_ids"], ["MUS-002"])


if __name__ == "__main__":
    unittest.main()
