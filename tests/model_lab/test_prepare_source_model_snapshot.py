import hashlib, json, sys, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/model_lab"))
from prepare_source_model_snapshot import prepare_snapshot

class PrepareSourceModelSnapshotTests(unittest.TestCase):
    def make_source(self, root):
        source = root / "source"; source.mkdir()
        weights = b"owner-provisioned-source-weights"
        (source / "model.safetensors").write_bytes(weights)
        config = {"model_type":"llama","architectures":["LlamaForCausalLM"],"hidden_size":576,"num_hidden_layers":30,"vocab_size":49152}
        tokenizer_config = {"vocab_size":49152,"chat_template":"<|im_start|>{{ message }}<|im_end|>"}
        (source / "config.json").write_text(json.dumps(config), encoding="utf-8")
        (source / "tokenizer_config.json").write_text(json.dumps(tokenizer_config), encoding="utf-8")
        for name, content in (("tokenizer.json","{}"),("special_tokens_map.json","{}"),("vocab.json","{}"),("merges.txt","#version: 0.2\n")):
            (source / name).write_text(content, encoding="utf-8")
        return source, hashlib.sha256(weights).hexdigest()

    def test_prepares_verified_owner_provisioned_snapshot(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); source, expected=self.make_source(root); output=root/"prepared"
            result=prepare_snapshot(source, output, expected_weight_sha256=expected, expected_weight_bytes=(source/"model.safetensors").stat().st_size, part_bytes=8)
            self.assertEqual(result["weight_sha256"], expected)
            self.assertEqual(result["part_count"], 4)
            self.assertFalse(result["network_download_performed_by_script"])
            self.assertTrue((output/"parts/manifest.json").is_file())
            self.assertTrue((output/"metadata/tokenizer_config.json").is_file())
            self.assertTrue((output/"source_snapshot_manifest.json").is_file())

    def test_rejects_unpinned_source_weight_hash(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); source,_=self.make_source(root)
            with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
                prepare_snapshot(source,root/"prepared",expected_weight_sha256="0"*64,expected_weight_bytes=(source/"model.safetensors").stat().st_size)

    def test_rejects_missing_tokenizer_asset(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); source,expected=self.make_source(root); (source/"tokenizer_config.json").unlink()
            with self.assertRaisesRegex(ValueError,"tokenizer_config.json"):
                prepare_snapshot(source,root/"prepared",expected_weight_sha256=expected,expected_weight_bytes=(source/"model.safetensors").stat().st_size)

if __name__ == "__main__":
    unittest.main()
