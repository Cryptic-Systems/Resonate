import struct
import tempfile
import unittest
from pathlib import Path

from tools.model_lab.audit_gguf_metadata import GGUFError, inspect_gguf, validate


def _gguf_string(value):
    encoded = value.encode("utf-8")
    return struct.pack("<Q", len(encoded)) + encoded


def _fixture(path, architecture="llama", template="<|im_start|>assistant<|im_end|>"):
    entries = []
    entries.append(_gguf_string("general.architecture") + struct.pack("<I", 8) + _gguf_string(architecture))
    entries.append(
        _gguf_string("tokenizer.ggml.tokens")
        + struct.pack("<I", 9)
        + struct.pack("<IQ", 8, 3)
        + _gguf_string("a") + _gguf_string("b") + _gguf_string("c")
    )
    entries.append(_gguf_string("tokenizer.chat_template") + struct.pack("<I", 8) + _gguf_string(template))
    path.write_bytes(
        b"GGUF"
        + struct.pack("<IQQ", 3, 1, len(entries))
        + b"".join(entries)
    )


class GGUFMetadataAuditTests(unittest.TestCase):
    def test_reads_header_metadata_and_validates_expected_fields(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "tiny.gguf"
            _fixture(path)
            report = inspect_gguf(path)
            self.assertEqual(report["version"], 3)
            self.assertEqual(report["tensor_count"], 1)
            self.assertEqual(report["metadata"]["tokenizer.ggml.tokens"]["array_length"], 3)
            self.assertEqual(validate(report, "llama", 3, True), [])

    def test_rejects_architecture_vocabulary_and_template_mismatch(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "tiny.gguf"
            _fixture(path, architecture="other", template="plain text")
            report = inspect_gguf(path)
            errors = validate(report, "llama", 4, True)
            self.assertEqual(len(errors), 3)

    def test_rejects_invalid_magic_and_truncated_metadata(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "invalid.gguf"
            path.write_bytes(b"NOPE")
            with self.assertRaisesRegex(GGUFError, "magic"):
                inspect_gguf(path)
            path.write_bytes(b"GGUF" + struct.pack("<IQQ", 3, 1, 1))
            with self.assertRaisesRegex(GGUFError, "truncated"):
                inspect_gguf(path)


if __name__ == "__main__":
    unittest.main()
