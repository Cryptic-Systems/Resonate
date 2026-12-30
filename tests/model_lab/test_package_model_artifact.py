import json
import tempfile
import unittest
from pathlib import Path

from tools.model_lab.package_model_artifact import assemble_artifact, split_artifact


class ModelArtifactPackagingTests(unittest.TestCase):
    def test_split_and_reassemble_preserves_exact_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "model.gguf"
            payload = bytes(range(256)) * 5
            source.write_bytes(payload)
            parts = root / "parts"
            manifest = split_artifact(source, parts, part_bytes=300)
            self.assertEqual(len(payload), manifest["source_size_bytes"])
            self.assertEqual(5, len(manifest["parts"]))
            output = root / "rebuilt.gguf"
            result = assemble_artifact(parts, output)
            self.assertEqual(payload, output.read_bytes())
            self.assertEqual(manifest["sha256"], result["sha256"])

    def test_rejects_corrupted_part(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "model.gguf"
            source.write_bytes(b"resonate-model-artifact" * 20)
            parts = root / "parts"
            split_artifact(source, parts, part_bytes=100)
            part = parts / "part-0001.bin"
            part.write_bytes(part.read_bytes() + b"x")
            with self.assertRaisesRegex(ValueError, "size mismatch|SHA-256 mismatch"):
                assemble_artifact(parts, root / "rebuilt.gguf")

    def test_rejects_part_size_above_safe_git_limit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "model.gguf"
            source.write_bytes(b"x")
            with self.assertRaises(ValueError):
                split_artifact(source, root / "parts", part_bytes=50 * 1024 * 1024)

    def test_rejects_nonempty_output_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "model.gguf"
            source.write_bytes(b"x")
            parts = root / "parts"
            parts.mkdir()
            (parts / "stale.bin").write_bytes(b"old")
            with self.assertRaisesRegex(ValueError, "must be empty"):
                split_artifact(source, parts)


if __name__ == "__main__":
    unittest.main()
