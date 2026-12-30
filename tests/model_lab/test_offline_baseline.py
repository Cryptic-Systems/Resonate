import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "model_lab"))
import run_offline_baseline


class OfflineBaselineRunnerTests(unittest.TestCase):
    def _fixture(self, root: Path, case_count: int = 33):
        runner = root / "llama-cli"
        runner.write_text("#!/bin/sh\n", encoding="utf-8")
        runner.chmod(0o755)
        model = root / "model.gguf"
        model.write_bytes(b"fixture-model-bytes")
        cases = root / "cases.jsonl"
        with cases.open("w", encoding="utf-8") as stream:
            for index in range(case_count):
                stream.write(json.dumps({"case_id": f"CASE-{index:02d}", "prompt": f"Prompt {index}"}) + "\n")
        return runner, model, cases

    def test_runs_fixed_suite_and_preserves_raw_outputs_and_metadata(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            runner, model, cases = self._fixture(root)
            output = root / "out" / "raw_outputs.jsonl"
            metadata = root / "out" / "run_metadata.json"
            argv = [
                "run_offline_baseline.py", "--runner", str(runner), "--model", str(model),
                "--cases", str(cases), "--output", str(output), "--metadata", str(metadata),
            ]
            completed = subprocess.CompletedProcess([], 0, stdout="Baseline response\n", stderr="runner diagnostics\n")
            with patch.object(sys, "argv", argv), patch.object(
                run_offline_baseline, "verify_network_isolation", return_value={"enforcement": "test"}
            ), patch.object(run_offline_baseline.subprocess, "run", return_value=completed) as run:
                self.assertEqual(run_offline_baseline.main(), 0)

            rows = [json.loads(line) for line in output.read_text(encoding="utf-8").splitlines()]
            self.assertEqual(len(rows), 33)
            self.assertEqual(rows[0], {"case_id": "CASE-00", "response": "Baseline response\n"})
            runner_calls = [
                call for call in run.call_args_list
                if call.args and call.args[0] and call.args[0][0] == str(runner)
            ]
            self.assertEqual(len(runner_calls), 33)
            command = runner_calls[0].args[0]
            self.assertIn("--temp", command)
            self.assertIn("0.0", command)
            self.assertIn("--top-p", command)
            self.assertIn("1.0", command)
            prompt = (root / "out" / "prompts" / "CASE-00.prompt.txt").read_text(encoding="utf-8")
            self.assertIn("<|im_start|>system\n" + run_offline_baseline.SYSTEM_PROMPT, prompt)
            self.assertIn("<|im_start|>user\nPrompt 0<|im_end|>", prompt)
            details = json.loads(metadata.read_text(encoding="utf-8"))
            self.assertEqual(details["case_count"], 33)
            self.assertEqual(details["generation"]["context_tokens"], 2048)
            self.assertIsNone(details["automatic_quality_score"])
            self.assertEqual(details["review_status"], "awaiting human rubric review")
            self.assertTrue((root / "out" / "stderr" / "CASE-00.stderr.txt").is_file())

    def test_rejects_incomplete_suite_before_invoking_runner(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            runner, model, cases = self._fixture(root, case_count=32)
            argv = [
                "run_offline_baseline.py", "--runner", str(runner), "--model", str(model),
                "--cases", str(cases), "--output", str(root / "out" / "raw.jsonl"),
                "--metadata", str(root / "out" / "meta.json"),
            ]
            with patch.object(sys, "argv", argv), patch.object(
                run_offline_baseline, "verify_network_isolation", return_value={"enforcement": "test"}
            ), patch.object(run_offline_baseline.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "Expected exactly 33"):
                    run_offline_baseline.main()
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
