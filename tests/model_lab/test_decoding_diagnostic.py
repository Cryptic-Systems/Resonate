import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "model_lab"))
import run_decoding_diagnostic


class DecodingDiagnosticTests(unittest.TestCase):
    def _fixture(self, root: Path, validation_count: int = 12):
        runner = root / "llama-cli"
        runner.write_text("#!/bin/sh\n", encoding="utf-8")
        runner.chmod(0o755)
        model = root / "model.gguf"
        model.write_bytes(b"fixture-model-bytes")
        cases = root / "cases.jsonl"
        with cases.open("w", encoding="utf-8") as stream:
            for index in range(validation_count):
                stream.write(json.dumps({
                    "case_id": f"VAL-{index:02d}", "prompt": f"Validation prompt {index}",
                    "split": "validation",
                }) + "\n")
            for index in range(21):
                stream.write(json.dumps({
                    "case_id": f"HELD-{index:02d}", "prompt": f"Held out prompt {index}",
                    "split": "held_out",
                }) + "\n")
        return runner, model, cases

    def test_runs_two_conditions_on_validation_only(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            runner, model, cases = self._fixture(root)
            output, metadata = root / "out" / "raw.jsonl", root / "out" / "meta.json"
            argv = [
                "run_decoding_diagnostic.py", "--runner", str(runner), "--model", str(model),
                "--cases", str(cases), "--output", str(output), "--metadata", str(metadata),
            ]
            completed = subprocess.CompletedProcess([], 0, stdout="diagnostic response\n", stderr="runner log\n")
            with patch.object(sys, "argv", argv), patch.object(
                run_decoding_diagnostic, "verify_network_isolation", return_value={"enforcement": "test"}
            ), patch.object(run_decoding_diagnostic.subprocess, "run", return_value=completed) as run:
                self.assertEqual(run_decoding_diagnostic.main(), 0)

            rows = [json.loads(line) for line in output.read_text(encoding="utf-8").splitlines()]
            self.assertEqual(len(rows), 24)
            self.assertEqual({row["case_id"] for row in rows}, {f"VAL-{i:02d}" for i in range(12)})
            self.assertEqual({row["condition"] for row in rows}, {"repeat_penalty_1_1", "extended_budget_512"})
            self.assertEqual(run.call_count, 24)
            commands = [call.args[0] for call in run.call_args_list]
            repeat_command = next(command for command in commands if "--repeat-penalty" in command and command[command.index("--repeat-penalty") + 1] == "1.1")
            budget_command = next(command for command in commands if "-n" in command and command[command.index("-n") + 1] == "512")
            self.assertIn("256", repeat_command[repeat_command.index("-n") + 1])
            self.assertIn("1.0", budget_command[budget_command.index("--repeat-penalty") + 1])
            details = json.loads(metadata.read_text(encoding="utf-8"))
            self.assertEqual(details["validation_case_count"], 12)
            self.assertEqual(details["held_out_case_count_excluded"], 21)
            self.assertIsNone(details["automatic_quality_score"])

    def test_rejects_incomplete_validation_set_before_inference(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            runner, model, cases = self._fixture(root, validation_count=11)
            argv = [
                "run_decoding_diagnostic.py", "--runner", str(runner), "--model", str(model),
                "--cases", str(cases), "--output", str(root / "out" / "raw.jsonl"),
                "--metadata", str(root / "out" / "meta.json"),
            ]
            with patch.object(sys, "argv", argv), patch.object(
                run_decoding_diagnostic, "verify_network_isolation", return_value={"enforcement": "test"}
            ), patch.object(run_decoding_diagnostic.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "Expected exactly 12 validation"):
                    run_decoding_diagnostic.main()
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
