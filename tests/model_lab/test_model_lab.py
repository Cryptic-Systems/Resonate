import hashlib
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


    def test_package_audit_verifies_expected_single_file_sha256(self):
        with tempfile.TemporaryDirectory() as temp:
            model = Path(temp) / "model.gguf"
            payload = b"pinned-resonate-model"
            model.write_bytes(payload)
            expected = hashlib.sha256(payload).hexdigest()
            result = self.run_tool(AUDITOR, model, "--expected-sha256", expected)
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            self.assertTrue(report["expected_sha256_matches"])
            self.assertEqual(report["expected_sha256"], expected)

    def test_package_audit_rejects_expected_sha256_mismatch(self):
        with tempfile.TemporaryDirectory() as temp:
            model = Path(temp) / "model.gguf"
            model.write_bytes(b"not-the-pinned-model")
            result = self.run_tool(AUDITOR, model, "--expected-sha256", "0" * 64)
            self.assertEqual(result.returncode, 3)
            report = json.loads(result.stdout)
            self.assertFalse(report["expected_sha256_matches"])

    def test_expected_sha256_is_restricted_to_a_single_file_and_valid_hex(self):
        with tempfile.TemporaryDirectory() as temp:
            package = Path(temp) / "package"
            package.mkdir()
            (package / "weights.gguf").write_bytes(b"weights")
            directory_result = self.run_tool(
                AUDITOR, package, "--expected-sha256", "0" * 64
            )
            self.assertEqual(directory_result.returncode, 1)
            self.assertIn("single file", directory_result.stderr)

            model = package / "weights.gguf"
            invalid_result = self.run_tool(
                AUDITOR, model, "--expected-sha256", "not-a-digest"
            )
            self.assertEqual(invalid_result.returncode, 1)
            self.assertIn("64 hexadecimal", invalid_result.stderr)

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
        self.assertEqual(len(rows), 33)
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
        self.assertEqual(len(product_cases), 13)
        self.assertTrue(all(row.get("source_refs") for row in product_cases))
        self.assertTrue(all(row["split"] in {"validation", "held_out"} for row in product_cases))
        self.assertGreaterEqual(sum(row["split"] == "held_out" for row in product_cases), 10)

    def test_approved_candidate_lock_pins_artifact_and_preserves_hard_gates(self):
        lock_path = ROOT / "research/resonate_model_lab/approved_candidate_lock.json"
        lock = json.loads(lock_path.read_text(encoding="utf-8"))
        self.assertEqual(lock["schema_version"], 1)
        self.assertEqual(lock["status"], "approved_for_experiment_not_production")
        self.assertEqual(lock["candidate"], "SmolLM2-360M-Instruct")
        self.assertEqual(
            lock["upstream"]["repository_snapshot_revision"],
            "a10cc1512eabd3dde888204e902eca88bddb4951",
        )
        self.assertEqual(lock["upstream"]["weight_revision"], "c15f933c73438218a2bc078446c513173cc4f06a")
        self.assertEqual(lock["upstream"]["weight_revision_status"], "reference_weight_blob_pinned_conversion_input_not_attested")
        self.assertEqual(lock["upstream"]["reference_weight_artifact"]["sha256"], "e6bffe7435d7ddc10fd3b9a9efd429dafbacb1cb17015fb5562664e7532bf86e")
        self.assertEqual(lock["upstream"]["reference_weight_artifact"]["xet_hash"], "a24f4ebae72bd0ae8ea5962912e838391092a7408702fa7c38291ab61026143e")
        self.assertEqual(
            lock["upstream"]["weight_revision_status"],
            "reference_weight_blob_pinned_conversion_input_not_attested",
        )
        artifact = lock["quantized_artifact"]
        self.assertEqual(
            artifact["revision"],
            "b1e3ab65a0ec0d4de842acb6c0d2f45f0ae00338",
        )
        self.assertRegex(artifact["sha256"], r"^[0-9a-f]{64}$")
        self.assertRegex(artifact["xet_hash"], r"^[0-9a-f]{64}$")
        self.assertIsNone(artifact["exact_byte_size"])
        gates = lock["gates"]
        self.assertEqual(gates["complete_package_max_bytes"], 300_000_000)
        self.assertIs(gates["network_disabled_for_inference_and_benchmark"], True)
        self.assertIs(gates["automatic_downloads"], False)
        self.assertIs(gates["production_approval"], False)
        self.assertIs(gates["android_runtime_integration"], False)
        self.assertIs(gates["model_actions"], False)
        self.assertIs(gates["distillation_or_teacher_generated_data"], False)
        self.assertTrue(any("conversion" in note.lower() for note in lock["upstream"]["notes"]))
        self.assertEqual(
            lock["quantized_artifact"]["conversion_provenance_status"],
            "reference_source_weight_pinned_conversion_input_not_attested",
        )
        self.assertIsNone(lock["quantized_artifact"]["conversion_source_weight_sha256"])
        self.assertIn("fc83a9e58479e4dd70054daa7afe5184c1bbe545", lock["quantized_artifact"]["quantizer_runtime_reference"])

        baseline = lock["baseline_comparator"]
        self.assertEqual(baseline["candidate"], "SmolLM2-135M-Instruct")
        self.assertEqual(
            baseline["status"],
            "approved_for_comparative_experiment_only_not_production",
        )
        self.assertEqual(
            baseline["quantized_artifact"]["revision"],
            "bc0c9750aafd6018c0bf14262d2e6a58017bf500",
        )
        self.assertEqual(
            baseline["quantized_artifact"]["file"],
            "SmolLM2-135M-Instruct-Q4_K_M.gguf",
        )
        self.assertEqual(
            baseline["quantized_artifact"]["sha256"],
            "bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169",
        )
        self.assertEqual(
            baseline["quantized_artifact"]["xet_hash"],
            "4f2c8afe65b92497643dbee5024827d8fd18d3688a92e8dcdb7822e548d72948",
        )
        self.assertIsNone(baseline["quantized_artifact"]["exact_byte_size"])
        self.assertEqual(baseline["upstream"]["weight_revision"], "6b3d851cd28e23bd801765dc95ba124bdbc19d52")
        self.assertEqual(baseline["upstream"]["weight_revision_status"], "reference_weight_blob_pinned_conversion_input_not_attested")
        self.assertEqual(baseline["upstream"]["reference_weight_artifact"]["sha256"], "5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c")
        self.assertEqual(baseline["upstream"]["reference_weight_artifact"]["xet_hash"], "73b079dc7bd546aed26d20a82289bd752fc52a2fda13e7f2b551f3af73845b59")
        self.assertEqual(
            baseline["quantized_artifact"]["conversion_provenance_status"],
            "reference_source_weight_pinned_conversion_input_not_attested",
        )
        self.assertEqual(
            baseline["comparison"]["approximate_artifact_size_reduction_percent"],
            61.3,
        )
        self.assertEqual(
            baseline["quantized_artifact"]["quantizer_runtime_reference"],
            artifact["quantizer_runtime_reference"],
        )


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
