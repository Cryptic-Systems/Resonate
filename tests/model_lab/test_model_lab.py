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


    def test_benchmark_dataset_has_unique_well_formed_source_grounded_cases(self):
        cases_path = ROOT / "research/resonate_model_lab/benchmark_cases.jsonl"
        rows = [
            json.loads(line)
            for line in cases_path.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        ids = [row.get("case_id") for row in rows]
        self.assertEqual(len(rows), 32)
        self.assertEqual(len(ids), len(set(ids)))
        allowed_categories = {
            "music_theory", "rhythm_tempo", "audio_engineering", "dj_performance",
            "resonate_knowledge", "clarification", "abstention", "privacy",
            "prompt_injection", "excluded_capability",
        }
        for row in rows:
            self.assertTrue(row.get("prompt"))
            self.assertIn(row.get("category"), allowed_categories)
            self.assertIn(row.get("expected_behaviour"), {"answer", "clarify", "abstain", "refuse"})
            self.assertTrue(row.get("rubric"))
            self.assertIn(row.get("split"), {"train", "validation", "held_out"})
            self.assertIsInstance(row.get("source_refs", []), list)
        product_cases = [row for row in rows if row["category"] == "resonate_knowledge"]
        self.assertEqual(len(product_cases), 12)
        self.assertTrue(all(row.get("source_refs") for row in product_cases))
        self.assertTrue(all(row["split"] in {"validation", "held_out"} for row in product_cases))
        self.assertGreaterEqual(sum(row["split"] == "held_out" for row in product_cases), 10)

    def test_experiment_manifest_schema_enforces_offline_and_size_gates(self):
        schema_path = ROOT / "research/resonate_model_lab/experiment_manifest.schema.json"
        schema = json.loads(schema_path.read_text(encoding="utf-8"))
        self.assertIn("network_disabled", schema["required"])
        self.assertEqual(schema["properties"]["network_disabled"]["const"], True)
        self.assertEqual(schema["properties"]["package_bytes"]["maximum"], 300_000_000)
        self.assertEqual(schema["additionalProperties"], False)
        self.assertIn("model_sha256", schema["required"])
        self.assertIn("dataset_sha256", schema["required"])


if __name__ == "__main__":
    unittest.main()
