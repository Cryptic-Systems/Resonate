# Resonate DJ Workspace — Phase 1 Follow-ups and Phase 2 Plan

**Status:** Phase 1 foundation exit criteria met; follow-up hardening and renderer parity remain tracked work.  
**Baseline:** `Resonate-True-Apk` at `d676e369bd396b3b4d8acfc5a9eff040a258ea0e`

## 1. Phase 1 closure boundary

Phase 1 established the canonical project and execution foundation: versioned `MixProject` contracts; SQLite persistence and revision checks; deterministic execution-plan compilation and JSON round-trip coverage; source resolution with duration validation; immutable native render-job snapshots; source-revision revalidation; serialized export submissions; and recovery-aware offline export.

This is sufficient to proceed with Phase 2. It is not a claim that every future renderer capability, recovery edge case or device-level scenario is complete.

## 2. Remaining Phase 1 follow-up register

These are explicit follow-ups to the foundation, not blockers for beginning manual authoring. They remain open until their exit evidence is recorded.

### P1-F1 — Process-death publication reconciliation

**Gap:** The worker has durable job state and publication retry safeguards, but the complete set of process-death windows around MediaStore row creation, pending-row finalization, URI persistence and replacement of an existing export needs deterministic fault-injection coverage.

**Work:** Test interruption before row creation, after pending-row creation, during byte copy, after finalization and before the job descriptor records the published URI. Verify retry reuses or removes the correct pending row, never exposes a partial file as completed, retains an older completed export until replacement is verified, and converges after restart.

**Exit evidence:** Repeatable Android tests for each interruption boundary and a device-level restart test.

### P1-F2 — Source identity strength

**Gap:** Current source revision checks detect changes when the provider exposes a changed revision token. They are not cryptographic byte-level verification. The Dart export path deliberately rejects non-null stored fingerprints it cannot verify.

**Work:** Define source identity contracts for file and content-provider URIs; decide when content digests are practical; preserve fail-closed behaviour where stored identity evidence cannot be verified; test same-size/same-duration replacement and coarse provider tokens.

**Exit evidence:** Documented trust levels and tests proving unsupported identity claims are not accepted.

### P1-F3 — Project schema evolution

**Gap:** Project JSON is schema version 1 and rejects unknown schema versions. SQLite is version 11. Existing repository migration coverage includes the version 10-to-11 project-table migration, but this is not a complete forward/backward compatibility strategy for future project-document versions.

**Work:** Define explicit project JSON migrations; preserve unknown/newer versions without destructive overwrite; test every supported historical schema and defaults for new optional fields; define backup/restore behaviour for projects created by a newer app version.

**Exit evidence:** Versioned migration tests and a documented unsupported-newer-version recovery path.

### P1-F4 — Preview and export parity

**Gap:** Saved-project export intentionally rejects unsupported automation, beat/phrase alignment, normalization, energy progression, non-default gain/rate and unsupported transition overrides. Isolated Transition Studio preview executes a dedicated breakdown-drop envelope; other strategies use a disclosed reference blend rather than claiming full strategy execution.

**Work:** Implement shared transition/DSP semantics in preview and offline render; add golden/sample-level tests comparing envelopes, timing, gain and SFX placement; add explicit capability negotiation; cover SFX tail behaviour, cancellation and preview lifecycle cleanup.

**Exit evidence:** A capability matrix backed by parity tests for every feature marked supported.

### P1-F5 — Device lifecycle and recovery verification

**Gap:** Unit and CI coverage does not replace real-device validation of audio focus, route changes, app backgrounding, process recreation, storage pressure and long-running export recovery.

**Work:** Run a repeatable device matrix for preview start/stop, navigation away during preparation, background/foreground, audio-route changes and process death; include low-storage and provider/permission failures; record device, OS and build details.

**Exit evidence:** Completed device test report with no unresolved data-loss or stuck-job failures.

### P1-F6 — Storage budget and large-project stress

**Gap:** Storage budget and bounded project limits have been addressed at foundation level, but worst-case behaviour needs stress evidence across large libraries, 500-occurrence projects, large backups and concurrent exports.

**Work:** Measure peak temporary storage and memory during preparation, rendering, backup and publication; test quota/low-space failures and cleanup after cancellation/crash; confirm limits are enforced before expensive allocation and user data is preserved.

**Exit evidence:** Recorded stress-test results and deterministic cleanup tests.

## 3. Phase 2 — Manual mix creation

### Existing baseline

The current `DjManualMixScreen` supports naming a mix, searching playable library tracks, adding repeated song occurrences with distinct IDs, removing and drag-reordering occurrences, saving incomplete drafts, reopening projects, preserving transition decisions for unchanged adjacent occurrence pairs, editing transition SFX cues, and exporting through the saved-project execution plan with explicit unsupported-feature checks.

The canonical model already has cue-in/out, gain, playback rate, included/locked state, transition kind/duration/lock/overrides, global settings and automation. Several of these fields are not yet exposed as manual editing controls.

### Phase 2 gaps confirmed by code audit

1. **Track editing is incomplete.** The screen exposes add/remove/reorder, but not per-occurrence cue-in/out, gain, playback-rate, include/exclude or source replacement/relink controls.
2. **Lock semantics are not enforced in the screen.** `MixProjectTrack.locked` exists, but current remove and reorder handlers do not prevent changing locked occurrences.
3. **Transition editing is narrow.** The visible action edits SFX only; transition kind, duration, start, lock and supported overrides lack a complete manual workflow.
4. **Project settings are not configurable in the screen.** Sample rate, bitrate, default transition duration, target duration and other global settings are modelled but not surfaced as a coherent settings panel.
5. **Opening/closing track workflow is implicit.** First and last positions follow list order, but there is no explicit affordance for configuring opening/closing source cues.
6. **Conflict handling needs a user-facing recovery path.** Repository optimistic revision checks exist, but stale-write conflicts should offer reload/reconcile rather than only a raw save error.
7. **Screen-level regression coverage needs expansion.** Builder and repository tests exist; widget/integration coverage should verify create-edit-save-reopen, reorder/remove semantics, locked tracks and concurrent edits.

### Recommended implementation order

**P2-1 — Protect arrangement invariants**
- Enforce locked-track behaviour in remove and reorder operations.
- Add clear lock/unlock affordances and tests.
- Ensure reordering preserves transition decisions and automation ownership exactly as intended.

**P2-2 — Complete per-track manual controls**
- Add cue-in/out editing with duration-bound validation.
- Add gain and playback-rate controls with supported ranges.
- Add include/exclude and source replacement/relink flow.
- Keep controls attached to the track occurrence, not merely the library song ID.

**P2-3 — Complete transition controls**
- Expose transition kind, duration, lock and supported overrides.
- Preserve the existing SFX editor.
- Distinguish configured strategy from preview/export execution capability.

**P2-4 — Project settings and opening/closing workflow**
- Add settings UI for supported project settings and render format.
- Make first/last track source cue configuration clear.
- Validate target duration and show warnings without silently trimming or stretching.

**P2-5 — Save/reopen and conflict resilience**
- Add widget/integration tests for create, save incomplete, close/reopen, edit and save.
- Add stale-revision conflict recovery UI.
- Verify unsaved edits are not lost during navigation or transient failures.

**P2-6 — Manual workflow acceptance**
- Verify duplicate occurrences, changed ordering, removed tracks, saved transition SFX and incomplete drafts.
- Verify manual mode does not start Automatic DJ or mutate the playback queue.
- Keep export capability failures actionable and non-destructive.

## 4. Phase 2 acceptance criteria

A user can create, edit, save, close and reopen a manual project; configure track order, source windows and supported per-track settings; configure transitions and project settings; and recover from stale-save conflicts without losing the saved project.

A project may be saved while incomplete. Export readiness is separate validation and must not prevent draft persistence.

## 5. Scope separation

- Phase 2 delivers the manual authoring workflow.
- Transition Studio preview and full transition research remain later roadmap phases.
- Advanced renderer parity remains a separately tracked implementation effort.
- The P1 follow-ups above remain open until their exit evidence is recorded; Phase 2 progress does not silently close them.
