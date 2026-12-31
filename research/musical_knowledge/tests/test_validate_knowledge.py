import json
import tempfile
import unittest
from pathlib import Path

from research.musical_knowledge.tools.validate_knowledge import validate


ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "knowledge_record.schema.json"
SOURCES = ROOT / "sources.json"


def valid_record():
    return {
        "record_id": "TEST-001", "version": 1, "domain": "musical_foundations",
        "topic": "Test topic", "status": "draft", "canonical_explanation": "A grounded explanation.",
        "sources": [{"source_id": "OMT2-ASPN", "source_type": "specialist_educational",
                     "title": "American Standard Pitch Notation (ASPN)",
                     "url": "https://viva.pressbooks.pub/openmusictheory/chapter/aspn/",
                     "locator": "Section on pitch class", "supports": ["Defines pitch class."]}],
        "provenance": {"authoring_method": "ai_assisted_unreviewed", "created_date": "2026-12-31"},
        "review": {"review_status": "not_reviewed", "reviewers": []}
    }


class KnowledgeValidatorTests(unittest.TestCase):
    def run_records(self, lines):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "records.jsonl"
            path.write_text("\n".join(lines) + "\n", encoding="utf-8")
            return validate(SCHEMA, path, SOURCES)

    def test_valid_draft_passes(self):
        self.assertEqual(self.run_records([json.dumps(valid_record())]), [])


    def test_studio_production_domain_is_valid(self):
        record = valid_record()
        record["domain"] = "studio_production_sound_design"
        self.assertEqual(self.run_records([json.dumps(record)]), [])

    def test_unknown_domain_is_rejected(self):
        record = valid_record()
        record["domain"] = "made_up_domain"
        errors = self.run_records([json.dumps(record)])
        self.assertTrue(any("made_up_domain" in error for error in errors))

    def test_malformed_json_fails_with_line(self):
        errors = self.run_records(["{broken"])
        self.assertTrue(any(":1: malformed JSON" in error for error in errors))

    def test_duplicate_ids_fail(self):
        record = valid_record()
        errors = self.run_records([json.dumps(record), json.dumps(record)])
        self.assertTrue(any("duplicate record_id" in error for error in errors))

    def test_unknown_source_fails(self):
        record = valid_record()
        record["sources"][0]["source_id"] = "UNKNOWN"
        errors = self.run_records([json.dumps(record)])
        self.assertTrue(any("unknown source_id" in error for error in errors))

    def test_missing_locator_and_support_fail(self):
        record = valid_record()
        del record["sources"][0]["locator"]
        del record["sources"][0]["supports"]
        errors = self.run_records([json.dumps(record)])
        self.assertTrue(any("locator" in error for error in errors))
        self.assertTrue(any("supports" in error for error in errors))

    def test_draft_cannot_claim_reviewed(self):
        record = valid_record()
        record["review"]["review_status"] = "owner_reviewed"
        errors = self.run_records([json.dumps(record)])
        self.assertTrue(any("draft records must have" in error for error in errors))

    def test_approved_requires_specialist_review(self):
        record = valid_record()
        record["status"] = "approved"
        record["review"]["review_status"] = "owner_reviewed"
        record["review"]["reviewers"] = [{"role": "owner-product-reviewer", "independent": False}]
        errors = self.run_records([json.dumps(record)])
        self.assertTrue(any("requires specialist or independent review" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
