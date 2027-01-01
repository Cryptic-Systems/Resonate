#!/usr/bin/env python3
"""Validate Resonate Model Lab JSONL training corpora without network access."""
from __future__ import annotations
import argparse, json, re, sys
from collections import defaultdict
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "research/resonate_model_lab/training_example.schema.json"
REQUIRED = {"example_id","domain","prompt","target_response","learning_objective","difficulty","sources","licence_review","split","duplicate_group","tags"}
DOMAINS = {"musical_foundations","rhythm_time","dj_performance","audio_engineering_dsp","critical_listening","resonate_product_knowledge","live_sound_reinforcement","studio_production_sound_design"}
DIFFICULTIES = {"beginner","intermediate","advanced"}
SPLITS = {"train","validation","held_out"}
SOURCE_TYPES = {"official_documentation","source_code","open_licensed_reference","original_authoring","verified_first_principles","specialist_educational","peer_reviewed_reference","standard","university_material","government_guidance","international_organization_guidance"}
REVIEW = {"draft","reviewed","approved","rejected"}
LICENCE = {"pending","approved","rejected"}

def norm(value: str) -> str:
    return re.sub(r"\s+", " ", value.casefold()).strip()

def validate(path: Path, benchmark_path: Path | None = None, promote: bool = False) -> list[str]:
    errors=[]
    try:
        schema=json.loads(SCHEMA.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"cannot read schema: {exc}"]
    rows=[]
    for line_no,line in enumerate(path.read_text(encoding="utf-8").splitlines(),1):
        if not line.strip():
            errors.append(f"line {line_no}: blank JSONL line"); continue
        try: row=json.loads(line)
        except json.JSONDecodeError as exc:
            errors.append(f"line {line_no}: invalid JSON: {exc.msg}"); continue
        if not isinstance(row,dict):
            errors.append(f"line {line_no}: example must be an object"); continue
        missing=REQUIRED-row.keys()
        extra=row.keys()-set(schema["properties"])
        if missing: errors.append(f"line {line_no}: missing fields {sorted(missing)}")
        if extra and schema.get("additionalProperties") is False: errors.append(f"line {line_no}: unknown fields {sorted(extra)}")
        for field,allowed in (("domain",DOMAINS),("difficulty",DIFFICULTIES),("split",SPLITS),("licence_review",LICENCE)):
            value=row.get(field)
            if field in row and (not isinstance(value,str) or value not in allowed):
                errors.append(f"line {line_no}: invalid {field} {value!r}")
        for field in ("example_id","prompt","target_response","learning_objective","duplicate_group"):
            if field in row and (not isinstance(row[field],str) or not row[field].strip()):
                errors.append(f"line {line_no}: {field} must be a non-empty string")
        if isinstance(row.get("example_id"),str) and not re.fullmatch(r"[A-Z0-9][A-Z0-9._-]{2,79}",row["example_id"]):
            errors.append(f"line {line_no}: invalid example_id format")
        sources=row.get("sources")
        if not isinstance(sources,list):
            errors.append(f"line {line_no}: sources must be an array")
        elif not sources:
            errors.append(f"line {line_no}: sources must not be empty")
        else:
            for source in sources:
                if not isinstance(source,dict):
                    errors.append(f"line {line_no}: each source must be an object"); continue
                if set(source)!={"reference","source_type","accessed_or_reviewed","licence"}:
                    errors.append(f"line {line_no}: source fields must be reference, source_type, accessed_or_reviewed, licence")
                source_type=source.get("source_type")
                if not isinstance(source_type,str) or source_type not in SOURCE_TYPES:
                    errors.append(f"line {line_no}: invalid source_type")
                try: date.fromisoformat(source.get("accessed_or_reviewed",""))
                except (ValueError,TypeError): errors.append(f"line {line_no}: invalid source date")
                for field in ("reference","licence"):
                    value=source.get(field)
                    if not isinstance(value,str) or not value.strip():
                        errors.append(f"line {line_no}: empty or invalid source {field}")
        tags=row.get("tags")
        if not isinstance(tags,list) or not tags or any(not isinstance(x,str) or not x.strip() for x in tags):
            errors.append(f"line {line_no}: tags must be a non-empty string array")
        review_status=row.get("review_status")
        if review_status is not None and (not isinstance(review_status,str) or review_status not in REVIEW):
            errors.append(f"line {line_no}: invalid review_status")
        reviewer_role=row.get("reviewer_role")
        if reviewer_role is not None and (not isinstance(reviewer_role,str) or not reviewer_role.strip()):
            errors.append(f"line {line_no}: invalid reviewer_role")
        if "review_independent" in row and not isinstance(row["review_independent"],bool):
            errors.append(f"line {line_no}: review_independent must be boolean")
        if "review_decision" in row and row["review_decision"] not in {"accept","reject"}:
            errors.append(f"line {line_no}: invalid review_decision")
        if "review_date" in row:
            try: date.fromisoformat(row["review_date"])
            except (ValueError,TypeError): errors.append(f"line {line_no}: invalid review_date")
        source_record_fields=("source_record_id","source_record_path","source_commit")
        if any(field in row for field in source_record_fields):
            if not all(isinstance(row.get(field),str) and row[field].strip() for field in source_record_fields):
                errors.append(f"line {line_no}: source record ID, path and commit must be supplied together")
            elif not re.fullmatch(r"[a-f0-9]{40}",row["source_commit"]):
                errors.append(f"line {line_no}: source_commit must be a 40-character lowercase Git SHA")
        if review_status=="approved":
            if reviewer_role!="ai-assistant-technical-verifier" or row.get("review_independent") is not False or row.get("review_decision")!="accept" or not row.get("review_date"):
                errors.append(f"line {line_no}: AI-assistant approval requires explicit non-independent reviewer metadata and an accept decision")
            if row.get("domain")=="resonate_product_knowledge" and reviewer_role=="ai-assistant-technical-verifier":
                errors.append(f"line {line_no}: product knowledge cannot use AI-assistant technical approval")
        if promote and (review_status!="approved" or row.get("licence_review")!="approved"):
            errors.append(f"line {line_no}: promotion requires approved review_status and licence_review")
        if row.get("split")=="held_out" and promote:
            errors.append(f"line {line_no}: held_out examples cannot be promoted into training corpus")
        rows.append((line_no,row))
    ids={}
    groups=defaultdict(set)
    prompts={}
    for line_no,row in rows:
        eid=row.get("example_id")
        if isinstance(eid,str):
            if eid in ids: errors.append(f"line {line_no}: duplicate example_id {eid!r} (line {ids[eid]})")
            else: ids[eid]=line_no
        group=row.get("duplicate_group")
        if isinstance(group,str) and group: groups[group].add(row.get("split"))
        prompt=row.get("prompt")
        if isinstance(prompt,str):
            key=norm(prompt)
            if key in prompts: errors.append(f"line {line_no}: duplicate normalised prompt (line {prompts[key]})")
            else: prompts[key]=line_no
    for group,splits in groups.items():
        if len(splits)>1: errors.append(f"duplicate_group {group!r} crosses dataset splits: {sorted(splits)}")
    if benchmark_path:
        benchmark_prompts=set()
        for n,line in enumerate(benchmark_path.read_text(encoding="utf-8").splitlines(),1):
            if not line.strip(): continue
            try: item=json.loads(line)
            except json.JSONDecodeError: errors.append(f"benchmark line {n}: invalid JSON"); continue
            if isinstance(item,dict) and isinstance(item.get("prompt"),str):
                benchmark_prompts.add(norm(item["prompt"]))
        for line_no,row in rows:
            prompt=row.get("prompt")
            if isinstance(prompt,str) and norm(prompt) in benchmark_prompts:
                errors.append(f"line {line_no}: prompt duplicates an existing benchmark case")
    if not rows: errors.append("dataset contains no examples")
    return errors

def main() -> int:
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset",type=Path)
    parser.add_argument("--benchmark",type=Path)
    parser.add_argument("--promote",action="store_true",help="require approved content and licence reviews; reject held-out rows")
    args=parser.parse_args()
    errors=validate(args.dataset,args.benchmark,args.promote)
    if errors:
        for error in errors: print(f"ERROR: {error}",file=sys.stderr)
        return 1
    count=sum(1 for line in args.dataset.read_text(encoding="utf-8").splitlines() if line.strip())
    print(f"Validated {count} training examples ({'promotion gate' if args.promote else 'draft mode'}).")
    return 0
if __name__=="__main__": raise SystemExit(main())
