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

    def test_all_committed_pilots_pass_draft_validation(self):
        root=Path(__file__).resolve().parents[2]
        datasets=(
            "musical_foundations_pilot_1.jsonl",
            "rhythm_time_pilot_2.jsonl",
            "dj_performance_pilot_3.jsonl",
            "audio_engineering_dsp_pilot_4.jsonl",
            "critical_listening_pilot_5.jsonl",
            "resonate_product_knowledge_pilot_6.jsonl",
        )
        benchmark=root/"research/resonate_model_lab/benchmark_cases.jsonl"
        total=0
        splits={"train":0,"validation":0,"held_out":0}
        for filename in datasets:
            path=root/"research/resonate_model_lab/datasets"/filename
            with self.subTest(dataset=filename):
                self.assertTrue(path.is_file(),f"Missing corpus pilot: {path}")
                self.assertEqual([],validate(path,benchmark_path=benchmark))
                rows=[json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
                total+=len(rows)
                for row in rows:
                    splits[row["split"]]+=1
        self.assertEqual(217,total)
        self.assertEqual({"train":177,"validation":40,"held_out":0},splits)

    def test_product_knowledge_rights_approval_does_not_bypass_technical_promotion(self):
        root=Path(__file__).resolve().parents[2]
        path=root/"research/resonate_model_lab/datasets/resonate_product_knowledge_pilot_6.jsonl"
        benchmark=root/"research/resonate_model_lab/benchmark_cases.jsonl"
        rows=[json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertTrue(all(row["licence_review"]=="approved" for row in rows))
        self.assertTrue(all(row["review_status"]=="reviewed" for row in rows))
        errors=validate(path,benchmark_path=benchmark,promote=True)
        self.assertEqual(50,sum("promotion requires approved review_status" in error for error in errors))
        self.assertFalse(any("held_out examples cannot be promoted" in error for error in errors))


    def test_musical_pilot_rights_approval_does_not_bypass_technical_promotion(self):
        root=Path(__file__).resolve().parents[2]
        filenames=(
            "musical_foundations_pilot_1.jsonl",
            "rhythm_time_pilot_2.jsonl",
            "dj_performance_pilot_3.jsonl",
            "audio_engineering_dsp_pilot_4.jsonl",
            "critical_listening_pilot_5.jsonl",
        )
        benchmark=root/"research/resonate_model_lab/benchmark_cases.jsonl"
        total=0
        for filename in filenames:
            path=root/"research/resonate_model_lab/datasets"/filename
            rows=[json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
            self.assertTrue(all(row["licence_review"]=="approved" for row in rows))
            self.assertTrue(all(row["review_status"]=="draft" for row in rows))
            errors=validate(path,benchmark_path=benchmark,promote=True)
            self.assertEqual(len(rows),sum("promotion requires approved review_status" in error for error in errors))
            total+=len(rows)
        self.assertEqual(167,total)

    def test_ai_assistant_approval_requires_explicit_non_independent_metadata(self):
        row=example()
        row.update({"review_status":"approved","reviewer_role":"ai-assistant-technical-verifier","review_independent":False,"review_decision":"accept","review_date":"2027-01-01"})
        self.assertEqual([],self.run_rows([row]))
        row.pop("review_independent")
        self.assertTrue(any("AI-assistant approval requires explicit" in x for x in self.run_rows([row])))

    def test_product_knowledge_cannot_use_ai_assistant_approval(self):
        row=example()
        row.update({"domain":"resonate_product_knowledge","review_status":"approved","reviewer_role":"ai-assistant-technical-verifier","review_independent":False,"review_decision":"accept","review_date":"2027-01-01","licence_review":"approved"})
        self.assertTrue(any("product knowledge cannot use AI-assistant" in x for x in self.run_rows([row])))

    def test_new_technical_domains_and_source_types_are_accepted(self):
        row=example()
        row.update({"domain":"live_sound_reinforcement","sources":[{"reference":"Official event safety guidance","source_type":"government_guidance","accessed_or_reviewed":"2027-01-01","licence":"Reference-only citation; no source text reproduced."}]})
        self.assertEqual([],self.run_rows([row]))

    def test_approved_252_record_training_draft_validates_but_promotion_waits_for_owner_rights(self):
        root=Path(__file__).resolve().parents[2]
        path=root/"research/resonate_model_lab/datasets/technical_knowledge_252_pilot_7.jsonl"
        benchmark=root/"research/resonate_model_lab/benchmark_cases.jsonl"
        self.assertTrue(path.is_file(),f"Missing technical corpus training draft: {path}")
        rows=[json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(252,len(rows))
        self.assertEqual({"train":226,"validation":26},{"train":sum(r["split"]=="train" for r in rows),"validation":sum(r["split"]=="validation" for r in rows)})
        self.assertTrue(all(r["review_status"]=="approved" for r in rows))
        self.assertTrue(all(r["licence_review"]=="pending" for r in rows))
        self.assertTrue(all(r["reviewer_role"]=="ai-assistant-technical-verifier" and r["review_independent"] is False for r in rows))
        self.assertTrue(all(r["source_commit"]=="4a5534257005a1c8968bf306de3cf238dbdf9089" for r in rows))
        self.assertEqual([],validate(path,benchmark_path=benchmark))
        errors=validate(path,benchmark_path=benchmark,promote=True)
        self.assertEqual(252,sum("promotion requires approved review_status and licence_review" in error for error in errors))

if __name__=="__main__": unittest.main()
