import json, tempfile, unittest
from pathlib import Path
from tools.model_lab.validate_training_corpus import validate

def example(eid="MUS-001", split="train", group="grp-1"):
    return {
      "example_id":eid,"domain":"musical_foundations","prompt":"Explain a musical interval.",
      "target_response":"An interval is the distance in pitch between two notes.",
      "learning_objective":"Define interval.","difficulty":"beginner",
      "sources":[{"reference":"Original first-principles explanation","source_type":"verified_first_principles","accessed_or_reviewed":"2026-12-30","licence":"Original authoring; rights review pending"}],
      "licence_review":"pending","split":split,"duplicate_group":group,"tags":["interval"],
      "review_status":"draft","review_notes":"Pending subject-matter and rights review."
    }

class TrainingCorpusValidatorTests(unittest.TestCase):
    def run_rows(self, rows, promote=False):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"pilot.jsonl"
            path.write_text("\n".join(json.dumps(x) for x in rows)+"\n",encoding="utf-8")
            return validate(path,promote=promote)
    def test_accepts_draft_rows(self):
        self.assertEqual([],self.run_rows([example()]))
    def test_rejects_duplicate_ids(self):
        self.assertTrue(any("duplicate example_id" in x for x in self.run_rows([example(),example(group="grp-2")])))
    def test_rejects_duplicate_prompts(self):
        self.assertTrue(any("duplicate normalised prompt" in x for x in self.run_rows([example(),example(eid="MUS-002",group="grp-2")])))
    def test_rejects_split_leakage(self):
        self.assertTrue(any("crosses dataset splits" in x for x in self.run_rows([example(),example("MUS-002","validation") ])))
    def test_promotion_requires_both_approvals(self):
        self.assertTrue(any("promotion requires approved" in x for x in self.run_rows([example()],promote=True)))
    def test_promotion_rejects_held_out(self):
        row=example(split="held_out"); row["review_status"]="approved"; row["licence_review"]="approved"
        errors=self.run_rows([row],promote=True)
        self.assertTrue(any("held_out examples cannot be promoted" in x for x in errors))
    def test_rejects_unknown_fields(self):
        row=example(); row["model_action"]="play"
        self.assertTrue(any("unknown fields" in x for x in self.run_rows([row])))
    def test_rejects_missing_provenance(self):
        row=example(); row["sources"]=[]
        self.assertTrue(any("sources must not be empty" in x for x in self.run_rows([row])))

if __name__=="__main__": unittest.main()
