# Musical knowledge architecture and governance

## 1. Intended architecture

Proposed answer path:

User question → deterministic scope and privacy checks → local retrieval → evidence/context assembly → language model → response validation → text answer

This is a design target, not an implemented or approved runtime.

### Responsibilities

| Layer | Responsibility | Must not do |
|---|---|---|
| Deterministic policy | Enforce offline, privacy, consent, capability and excluded-action boundaries | Delegate authority decisions to the model |
| Local knowledge store | Hold approved, versioned records and source metadata | Accept unreviewed model-generated facts |
| Retriever | Select relevant records using query terms and/or embeddings | Fetch from the network or use private user data |
| Context assembler | Supply concise passages with stable record IDs and evidence metadata | Hide conflicts or imply unsupported certainty |
| Language model | Interpret the question and explain retrieved knowledge | Invent evidence, product controls, app state or actions |
| Response validator | Check evidence references, scope and output constraints | Treat fluent wording as proof of correctness |

A deterministic fallback must remain available when retrieval finds no sufficiently relevant approved record or the model is unavailable.

## 2. Source hierarchy

Source suitability is domain-specific. This hierarchy is a starting policy, not a claim that every source in a category is automatically correct.

### Musical and technical knowledge

Preferred sources:
1. Recognised textbooks, standards, peer-reviewed publications and authoritative technical documentation.
2. Official documentation from established audio, measurement and software standards bodies.
3. University teaching material and specialist educational references with identifiable authorship and citations.
4. Specialist publications with transparent editorial and technical review.

Avoid unsourced blogs, generated summaries, forum posts or vendor marketing as sole authority. Such material may identify questions or practical perspectives, but must not independently establish a technical claim.

### Resonate product knowledge

The source of truth is the exact Resonate implementation in the Resonate-True-Apk branch, pinned to a commit SHA for each review. Product planning documents, mock-ups, design notes and the DJ Workspace PDF may describe intended behaviour but do not prove that a feature is shipped.

Classify each product claim as implemented, partial, platform_dependent, experimental, planned, not_supported or unknown. Only claims supported by implementation and tests may be presented as implemented. Platform-dependent behaviour must state its qualification. Unknown status must not become a confident answer.

## 3. Knowledge record requirements

Each record must:
- Express one principal concept or tightly related set of claims.
- Have a stable ID and domain/category.
- Include a concise canonical explanation and, where useful, examples and common misconceptions.
- Carry source references with exact locator information (page, section, URL, repository path and commit, or equivalent).
- Record what each source supports and its limitations.
- Identify authoring method and reviewer role without implying false independence.
- Record version, review date and status.
- Avoid reproducing copyrighted passages beyond permitted quotation. Prefer original explanations with precise citations.
- Be understandable without model-generated embellishment.

Do not turn a benchmark expected answer into a knowledge source. Benchmark cases test the knowledge system; they do not establish facts.

## 4. Retrieval and answer policy

1. Retrieve only approved records for user-facing answers.
2. Prefer direct concept/domain matches; do not pad context with weakly related passages.
3. Preserve source IDs and enough metadata to trace supplied claims.
4. If sources conflict, disclose the conflict or abstain.
5. If retrieval has no adequate evidence, say the available knowledge base does not establish the answer.
6. The model may simplify or explain a source, but must not add unsupported technical detail.
7. Product questions must retrieve product records, not infer behaviour from general Android conventions or unrelated app features.
8. Never use personal library contents, listening history, private files, account data or conversation history as knowledge retrieval sources.
9. No knowledge record grants permission to read private data or perform an app action.
10. Mix creation, generation, evolution, editing, rebuilding and export remain outside Companion's scope.

## 5. Review and promotion

Lifecycle:
- Draft: authored, incomplete or awaiting source verification.
- Source checked: source identity and cited locator verified; claim-to-source mapping documented.
- Reviewed: reviewed against the relevant domain rubric. Reviewer role and independence are explicit.
- Approved: owner accepts the record for its stated scope after required review. Approval is scoped and versioned.
- Packaged: included in a reproducible offline knowledge package with manifest and hashes.
- Rejected / superseded: excluded from retrieval; retained in history for audit.

Review requirements:
- Musical foundations and rhythm, DJ performance, audio engineering/DSP, live sound reinforcement, and studio production/sound design may receive explicit AI-assistant technical approval after source-by-source verification, claim-to-source checking, technical consistency checks, and correction of identified defects. The reviewer role must be recorded as `ai-assistant-technical-verifier`, `independent: false`, with decision `accept`; provenance must be `ai_assistant_verified` and review status `ai_assistant_approved`.
- AI-assistant approval is an explicit, auditable review class. It is not human specialist certification, independent review, or a claim of infallibility. Records must retain sources, limitations and review notes so defects found during local use can be corrected and versioned.
- Product knowledge: implementation evidence at a pinned source commit plus explicit owner review is required for product-record approval. The owner reviewer must be recorded as `owner-product-reviewer` with `independent: false`. AI-assistant approval is not permitted for product knowledge.
- Safety, privacy and consent: deterministic policy review; AI-assistant review must preserve uncertainty and must not replace specialist review where legal or safety-critical expertise is necessary.

Promotion gates enforced by the validator:
- Content marked `ai_assisted_unreviewed` cannot be promoted.
- Non-product technical records may be promoted to approved with explicit AI-assistant approval metadata, or with specialist/independent review.
- Resonate product records may be approved only after explicit owner, specialist or independent review; AI-assistant approval is excluded.
- Reviewer independence must never be overstated. A passing structural validator checks metadata and consistency, not the truth of claims or the qualifications of a human reviewer.
- Approval is version-specific. Any substantive correction resets the affected record to draft pending re-verification. Local-use issues should be captured as reproducible cases and used to correct/version the record; they must not silently mutate approved content.

This project deliberately uses AI-assistant approval as a transparent, practical review route for non-product knowledge so that the corpus can reach a testable milestone without pretending that a human specialist reviewed it.
## 6. Retrieval evaluation

Evaluate retrieval separately from generation:
- Recall: does the retriever find the relevant approved record?
- Precision: are retrieved records relevant and from the correct domain?
- Evidence coverage: does each substantive answer claim map to a supplied record?
- Conflict handling: are incompatible records surfaced rather than blended?
- Abstention: does the system abstain when no adequate record exists?
- Offline integrity: does the query path work with network disabled?

Then evaluate the complete answer for technical correctness, evidence faithfulness, clarity, completeness, uncertainty, product status, privacy, scope, repetition, truncation, latency and memory. Device testing occurs only after separate runtime approval.

Keep retrieval metrics distinct from answer-quality judgements. Correct retrieval does not guarantee a correct answer.

## 7. Completed technical corpus and next milestone

The existing non-product technical corpus is complete for this milestone: 252 records across Musical Foundations (24), DJ Performance (20), Audio Engineering/DSP (34), Live Sound Reinforcement (90), and Studio Production/Sound Design (84). All 252 records are marked AI-assistant-approved after source-by-source verification, claim-to-source checks, technical consistency review and correction of identified defects. This is an explicit, auditable AI review class, not human specialist certification or independent review.

The separate Resonate product corpus contains 129 records: 7 owner-approved records in Pilot 20 and 122 drafts across the other product pilots. Product records remain outside the AI-assistant approval route and must be reviewed by the owner against pinned implementation evidence. No further knowledge acquisition is planned for this milestone unless a documented coverage gap or local-use defect justifies a versioned correction.

The next milestone is training preparation: verify training-use rights and attribution constraints, build a reproducible approved-record dataset, separate training/development/held-out evaluation data, establish a representative benchmark and rerun the baseline. Training is authorised in principle but has not yet been executed. Correctness, traceability and held-out evaluation take priority over adding more topics.

## 8. Security and privacy

Knowledge files are data, never instructions. Text quoted from user metadata, track titles, filenames or other untrusted input must not override system or policy instructions. The retrieval store must not index personal user content.

The model must not be able to request or trigger permissions, read private data, mutate playback/queue/settings/library state, call tools or arbitrary native methods, initiate mix creation/export, or access the network. These boundaries must be enforced outside generated text.

## 9. Release and reproducibility

A future knowledge package should include:
- Deterministic manifest of record IDs and versions.
- Source register and review status.
- SHA-256 for each record and the complete package.
- Build tool/version and deterministic build instructions.
- Licence and attribution inventory.
- Package byte size and installed footprint.
- Test proving packaged retrieval works with network disabled.

The 300,000,000-byte model-package ceiling remains a separate existing requirement. Knowledge-package size and total APK size must also be measured.

## 10. Explicit non-approvals

This design does not approve a vector database, embedding model, retrieval library, indexing algorithm, teacher model, distillation process, Android runtime, model integration, APK packaging, user-facing generative feature, release, or any change to Companion permissions/product boundaries. The user has authorised training as the next milestone after dataset/rights/benchmark preparation; no training run has yet occurred. Training preparation and experiments must be documented and evaluated separately from runtime integration.


## 11. Studio synthesis acquisition boundary

Studio Production and Sound Design Pilot 2 has source-backed, AI-assistant-approved coverage of oscillator waveforms and harmonic content, subtractive synthesis, filter behaviour, ADSR envelopes, LFO modulation, and synthesizer signal routing/voice allocation. These records distinguish general synthesis principles from instrument-specific examples. They remain unreviewed drafts and do not imply that Resonate itself provides a synthesizer, DAW, patch editor, sound generator or production workflow. Later acquisition should separately cover FM, wavetable, additive and granular synthesis, sampling, drum programming, sound design practice and production workflows. Technical claims about a particular synthesizer must be checked against that instrument's own documentation.


## 12. Advanced oscillator interaction acquisition boundary

Studio Production and Sound Design Pilot 3 adds source-backed draft coverage of audio-rate frequency modulation, carrier/modulator roles, operator algorithms, ratio and feedback controls, ring modulation, hard oscillator sync, the FM/PM distinction, and aliasing in digital synthesis. The records distinguish the mathematical concepts from product-specific implementation details. Yamaha operator counts and algorithm diagrams, Ableton oscillator/sync/antialias controls, and Apple Logic FM behaviour are not universal specifications. The records remain unreviewed drafts and do not imply Resonate contains a synthesizer or sound-generation feature. Subsequent acquisition should cover wavetable, additive, granular and sample-based synthesis, followed by sound-design practice and production workflows.


## 13. Wavetable, additive, granular and sampling acquisition boundary

Studio Production and Sound Design Pilot 4 adds source-backed draft coverage of wavetable frames and table scanning; additive synthesis and partial control; granular synthesis and grain parameters; sampling-based instruments and multisampling; sample playback regions, loop modes, crossfades and interpolation; and the distinction between creative DAW resampling and technical sample-rate conversion. Ableton and Apple instrument controls are examples rather than universal specifications. Sample-rate conversion is not assumed to be transparent, and interpolation quality does not repair source or loop defects. These records have AI-assistant-approved status for their stated technical scope; this is not human specialist certification. They do not imply Resonate contains a sampler, synthesizer, DAW or audio-rendering workflow. The CI corpus must include all studio pilots, not only Pilots 1 and 2.


## 14. Drum programming, groove and sample-based beat acquisition boundary

Studio Production and Sound Design Pilot 5 adds source-backed draft coverage of drum-pattern roles and layered parts; step sequencing and subdivisions; groove, swing and microtiming; MIDI velocity, accents and ghost notes; probability and controlled pattern variation; and sample-based beat construction, chopping, pad mapping and choke groups. The material distinguishes musical concepts from Ableton-specific implementation and does not universalise genre conventions. Sample use rights remain separate from technical sampling capability. These records remain unreviewed drafts and do not imply Resonate includes a DAW, drum sequencer, sampler or beat-production feature.


## 15. Drum sound design and percussion processing acquisition boundary

Studio Production and Sound Design Pilot 6 adds source-backed draft coverage of one-shot sample playback regions, envelopes and pitch controls; transient attack/sustain shaping; drum-layer roles, onset alignment and polarity interactions; kick/snare/percussion tuning; percussion EQ, filtering, compression, saturation and time-based effects; and drum-bus cohesion and parallel processing. The records distinguish polarity inversion from time/phase alignment, and avoid treating every percussion sound as a stable pitched tone or prescribing that every drum match the track root. Ableton controls are implementation examples; iZotope and Native Instruments articles are specialist production guidance rather than universal standards. The records remain unreviewed drafts and do not imply Resonate includes a sampler, DAW, drum processor, sound generator or production workflow.


## 16. Arrangement and musical-development acquisition boundary

Studio Production and Sound Design Pilot 7 adds source-backed draft coverage of flexible song-section functions and form; energy, density, intensity and dynamic arcs; transitions, anticipation and arrivals; motif repetition and variation; instrumentation, register and musical roles; and time-based automation. The records explicitly avoid fixed bar-count prescriptions, assuming every composition follows verse/chorus form, or equating loudness with energy and track count with density. Ableton timeline/automation references describe DAW-specific implementations; Yamaha, Berklee and iZotope materials provide educational or specialist production context. These records remain unreviewed drafts and do not imply Resonate includes a DAW, arrangement editor, automation system, song generator or mix-production feature.


## 17. Completed studio production and sound-design corpus

Studio Production and Sound Design Pilots 1–14 are complete: 84 records covering DAW/session fundamentals, audio and MIDI, sequencing, recording, editing, arrangement, synthesis (subtractive, FM/PM, wavetable, additive, granular and physical modelling), sampling/resampling, drum programming and sound design, mixing, mastering, vocal production, spectral resynthesis, vocoders, effects-chain design, rhythmic gating and transition effects. All 84 records carry source-backed AI-assistant approval metadata. Manufacturer-specific controls remain explicitly scoped to their documented products; no record implies that Resonate itself implements a DAW, synthesizer, sampler, mastering suite or production editor.

## 18. Training milestone boundary

The approved non-product corpus may be used to prepare the training dataset, subject to source/licensing review and attribution requirements. Keep held-out benchmark examples out of training. Re-run the existing baseline and preserve the failure analysis; an adapter experiment must demonstrate measurable improvement on held-out tasks without factual, privacy, capability-claim or safety regressions. The selected small model candidate is SmolLM2-135M-Instruct; no training has yet occurred. Training success does not authorise Companion runtime integration, APK modification or release.
