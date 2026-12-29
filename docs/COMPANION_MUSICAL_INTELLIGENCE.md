# Companion Musical Intelligence: Capability Catalogue and Delivery Plan

**Status:** Approved scope; Gate 0 foundation implementation in progress  
**Source-of-truth baseline:** `Resonate-True-Apk`  
**Feature branch:** `feature/companion-musical-intelligence`  
**Scope note:** This document describes what Companion should understand and, where authorized, operate. A listed capability is not automatically an implementation claim or an authorization to execute it.

## 1. Product direction

Companion is Resonate's conversational musical-intelligence interface. It should understand the app as a whole: its screens, playback system, library, user preferences, audio processing, DJ tools, Psychic integration, settings, and supported workflows.

It should not become a generic chatbot bolted onto a music player. The model interprets natural-language requests, reasons over trusted app context, explains available options, and proposes typed capability calls. Existing Resonate services remain the source of truth for app state and execution.

The existing deterministic Companion parser and command executor are retained as useful foundations and as an offline/failure fallback. Model integration must extend them rather than bypass established providers and services.

### Explicitly excluded from Companion

The following are outside this project, including future phases unless separately approved:

- **Intelligent mix creation, generation, evolution, editing, or rebuilding.** Companion must not create or evolve Resonate Intelligence mixes. Existing mix functionality remains an independent app subsystem.
- **Exporting.** Companion must not initiate or perform exports of mixes, playlists, audio, library data, profiles, settings, backups, or other user data. It may explain where an existing export feature is located, but it must not execute an export workflow.

These exclusions do not require removing or rewriting the existing mix engine or export features. They define the boundary of Companion's authority and model-facing capabilities. Do not expose existing create/evolve mix commands through the model.

## 1.1 Gate 0 implementation baseline

The first implementation slice establishes the boundary before adding any model provider:

- The legacy Ask Resonate quick-action surfaces no longer expose mix creation or mix evolution.
- The deterministic parser classifies mix creation/generation/evolution/edit/rebuild and export requests as excluded rather than executable commands.
- The offline knowledge catalogue now includes the verified playback automation and interruption policies, independent speed/pitch and loudness-normalization controls, Bluetooth/media-device behavior, DJ Mode transition preferences, and Advanced Settings destinations.
- These entries are knowledge-only or limited: their presence does not register model-callable actions. In particular, Companion cannot toggle audio-focus policy, change playback/DJ settings, reset learned feedback, or invoke Android system settings.
- The catalogue records platform constraints explicitly: audio focus cannot reliably distinguish every call from other focus losses, and the adaptive response level's resume window is bounded. Bluetooth and notification behavior remains partly Android/device-controlled.

### Companion parser and capability-registry boundary

The legacy Ask Resonate quick-action surfaces no longer expose mix creation or mix evolution. The deterministic parser classifies mix creation/generation/evolution/edit/rebuild and export requests as excluded rather than executable commands.
- The command executor no longer depends on `IntelligenceMixController`; it cannot call the mix-generation or mix-evolution APIs.
- Similar-track playback remains a queue of existing local recommendations and is described as such, not as creation of an Intelligence mix.
- `CompanionCapabilityRegistry` separates the full capability knowledge inventory from legacy local actions and future model-callable operations. All model-callable flags remain false until the model adapter and independent policy gate exist.
- Automated regression tests cover the exclusion boundary, supported legacy intents, unique capability IDs, and the empty model-callable set.

### Offline app knowledge catalogue

The codebase now includes `CompanionKnowledgeCatalog`, a read-only, searchable catalogue of verified user-facing capabilities. It covers:

- Local library, favorites, playlists, artist/album views, listening history, and discovery.
- Player, queue, playback preferences, crossfade, and repeat-one behavior.
- DSP, equalizer, audio leveling, visualization, and voice feedback.
- All nine listening modes and the existing Local Intelligence/Autopilot distinction.
- Psychic track analysis and acoustic calibration, including microphone-permission constraints.
- DJ workspace, Console, Transition Studio, and DJ Library.
- Existing mix-related screens and the Export Center as knowledge-only, explicitly excluded topics.
- Sleep timer, unverified alarm/routine scheduling, navigation, backup/restore, diagnostics, permissions/privacy, appearance, lyrics, notifications, and About.

Each entry carries a stable ID, domain, user-facing summary, search terms, screen reference, availability classification, limitations, and source evidence. Search results are informational only; they do not produce executable commands. In particular, mix generation/evolution/edit/rebuild and all exports remain outside Companion authority. The existing independent app screens and workflows are not removed by this catalogue.

The catalogue's regression tests cover stable IDs, domain retrieval, mode coverage, explicit mix/export exclusion, scheduler uncertainty, and bounded search.

### Consent-filtered context foundation

`CompanionContextAssembler` now provides a provider-neutral, immutable snapshot and an explicit per-request disclosure allowlist. It can represent current-track metadata, playback state, active mode, selected audio settings, sleep-timer state, aggregate library counts, local Intelligence mode, and an optional listening-session summary. Every user-data category defaults to **off**. The payload omits blank or invalid values and deliberately excludes file paths, song IDs, raw listening-event records, artist-frequency histories, permission tokens, and diagnostics.

This class is not a consent UI, does not persist or infer consent, and does not call a model. It is a safe serialization boundary for app integration to use only after a separate user-facing consent flow authorizes the exact disclosure. Tests verify default-deny behavior, category isolation, value filtering, and immutable payloads.

`CompanionAppContextReader` now connects that provider-neutral assembler to read-only observations from `MusicProvider`, `ModeProvider`, `LibraryProvider`, `PlaybackFeaturesProvider`, and `IntelligenceProvider`. It maps current-track title/artist, playback state and position/duration, queue length, repeat and shuffle state, active mode, crossfade state, playback speed and pitch, normalization enablement and target loudness, sleep-timer state, initialized-library aggregate counts, and local Intelligence enablement/autonomy. It does not expose individual library records, song IDs, file paths, listening-event histories, or session summaries. Uninitialized library counts remain absent. The reader itself never executes provider commands, and the payload still defaults to no user-data disclosure; callers must pass the separate per-request disclosure allowlist. Dedicated tests cover mapping, category isolation, unavailable values, and default-deny serialization.

### Provider-neutral model contract

`CompanionModelAdapter` now defines the provider-independent request boundary without selecting or implementing a local or cloud provider. `CompanionModelRequest` carries the user message, context revision, consent-filtered context payload, and explicit capability scope; its context and capability allowlist are copied into immutable request data. `CompanionModelResponseDecoder` accepts only a bounded JSON envelope containing a response message and, optionally, either a clarification question or one typed capability proposal. It rejects unknown fields, malformed types, unknown/excluded capabilities, oversized responses, and deeply nested/complex arguments. A decoded action remains untrusted proposal data: it does not execute, and it must still pass the independent policy gate and a future typed argument validator. No network calls, credentials, model memory, prompt persistence, or provider data flow have been added.

### Independent execution policy gate

`CompanionPolicyGate` is a separate default-deny authorization layer. It requires all of the following before a reviewed capability can be authorized:

- Separate model consent.
- A registered, implemented capability explicitly marked model-callable.
- Explicit inclusion in the user's granted capability scope.
- Current listening-mode permission for the requested interaction.
- A plan built against the current context revision.
- Assist-mode confirmation where the capability metadata requires it.
- Separate autonomous-mode enablement and a reversible, no-confirmation risk profile for autonomous execution.

Suggest mode is read-only. The gate does not execute commands, interpret arbitrary model text as code, request OS permissions, or promote legacy local commands to model-callable status. Currently the production registry marks every model-callable flag false, so all model-driven execution remains blocked. The policy tests use an isolated test fixture to exercise the future authorization path without exposing any production capability.
The context and knowledge catalogues must also be treated as structured data, not instructions. Track titles, artist names, playlist names, imported metadata, lyrics, and listening summaries can contain adversarial or misleading text; model adapters must keep these values in untrusted data fields and never let them override system policy or capability schemas.



This is a boundary/foundation slice, not completion of Gate 0. The remaining source inventory, route/settings catalogue, provider contracts, privacy/data-flow review, and policy/executor architecture are still required.

### Verified source constraints to carry into the design

- The app has two distinct concepts that must not be conflated: the existing local Intelligence/Autopilot system and the future conversational model. The current Intelligence settings expose Suggest, Assist, and Autopilot autonomy plus a separate Autopilot playback-consent switch. That consent authorizes the existing Autopilot playback behavior only; it is **not** consent for an external model, model prompts, cloud processing, or model memory.
- `IntelligenceSettingsStore` persists local recommendation preferences and feedback settings. Its settings-transfer feature is an existing independent export/import workflow and remains outside Companion execution authority.
- The reviewed `PRIVACY_POLICY.md` describes Resonate as local-first, says core library/recommendation/backup processing is local, and states that no account system or third-party analytics service is implemented. The current dependency manifest and Companion sources contain no model client/adapter. Any future cloud model must therefore be treated as a new data flow: separately opt-in, disclose provider/data/retention, update the privacy policy, and provide a model-off path before release.
- The current Modes Engine defines nine modes: Normal, Running, Workout, Driving, Work, Podcast, Motivation, Audiobook, and Sleep. `ModeProvider` exposes separate playback and interaction policies and coordinates playback, media sources, context, and motion. Companion should read the active mode and explain its policy; it must not bypass the mode's interaction/playback restrictions.
- `PlaylistService` implements ordinary playlist lookup, create, rename, delete, add/remove/reorder tracks, and read operations. These are real app capabilities, but Companion has no approved typed executor for them yet. Playlist mutations require exact target resolution and strong confirmation; they must never be routed to Intelligence mix APIs.
- `LibraryProvider` exposes favorites, library search/filtering, scan state, and scan operations. Library scanning may request Android media permission. Companion must not trigger a scan or permission prompt as a side effect of a question; permission status can be explained, while requests remain user-initiated.
- The current sleep timer is implemented inside `PlaybackFeaturesProvider` with an in-process periodic timer and fade/pause behavior. No durable alarm/routine scheduler has been verified, and the privacy policy says Resonate does not request exact-alarm permission. Companion must not promise scheduled alarms or persistence across process death/reboot.
- Psychic's Dart bridges expose specific track-analysis and acoustic-calibration method-channel operations. Calibration checks output-route suitability and requests optional microphone permission. Companion must use a typed facade over these operations, distinguish track analysis from microphone-based calibration, and never request microphone permission without a user-initiated calibration flow.
- The main app wires distinct providers for Music/Media3 playback, Intelligence, Autopilot, Modes, DSP/equalizer, crossfade, DJ Mode, playback features, library, playlists, and listening history. This provider map is the basis for the next contract inventory; the existence of a provider alone does not authorize a model call.


## 2. Capability knowledge versus execution authority

Companion must have a maintained, structured understanding of the full app capability surface. This should be represented by a capability catalogue/registry, not a giant prompt or model-generated assumptions.

Each capability entry should describe:

- Stable capability ID and human-readable name.
- Domain and concise explanation.
- Supported intents, typed input schema, and typed result schema.
- Required providers/services and app-state preconditions.
- Whether it is read-only, reversible, persistent, destructive, or externally consequential.
- Required consent, OS permissions, and confirmation level.
- Whether it works offline and its deterministic fallback.
- Error states, cancellation behavior, and whether undo is supported.
- Availability/version flags and evidence that the capability is actually implemented.

The model may only request registered capabilities. A policy layer outside the model validates arguments, current state, consent, permissions, risk, and freshness before execution. A capability being known or technically available never means it is automatically authorized.

Maintain two related views:

1. **App knowledge catalogue:** explains all user-facing app areas, settings, workflows, limitations, and troubleshooting.
2. **Executable capability registry:** exposes only reviewed operations with validated contracts and policy metadata.

The catalogue should distinguish **implemented**, **partially implemented**, **planned**, **unsupported**, and **excluded** items. Never tell a user an operation succeeded unless the underlying service confirms it.

## 3. Capability domains Companion should understand

The following is the proposed capability map. Existing code surfaces are identified where established by the initial source audit; proposed operations require a deeper implementation inventory and tests before being enabled.

### 3.1 Music library and discovery

Companion should understand:

- Library contents and current scan/indexing state.
- Search and filter tracks by title, artist, album, and other metadata actually indexed by Resonate.
- Browse artists, albums, genres, folders, and available library groupings where supported.
- Explain track metadata and identify when metadata is missing or uncertain.
- Find similar tracks using Resonate's existing recommendation and analysis services.
- Explain why a track or recommendation was surfaced, including evidence and confidence.
- Use listening history, completion/skip signals, and explicit feedback according to privacy settings.
- Explain library visibility restrictions and supported folder access limitations.
- Explain scan, permission, and missing-file problems; request confirmation before any operation that changes library indexing or access.

**Existing foundation:** library providers, local song database, listening history, recommendation/intelligence services, and Companion profile/pattern stores.

**Guardrails:** only recommend tracks present in the accessible library unless a separately approved external catalogue is introduced. Do not invent metadata or claim that a scan has completed without provider confirmation.

### 3.2 Playback and queue

Companion should understand and, after policy validation, support appropriate requests involving:

- Play, pause, resume, and stop.
- Next and previous track.
- Seek to a requested position or percentage.
- Current track, artist, album, playback position, duration, and playback state.
- Add a track to the queue; inspect, reorder, remove, or clear queue entries where supported.
- Explain queue order and why a track is queued.
- Repeat modes, including the distinction between Repeat One and crossfade behavior.
- Shuffle state and supported shuffle behavior.
- Playback speed and pitch.
- Volume and supported output/route selection.
- Crossfade settings and current transition behavior.
- Explain playback interruptions, audio focus, and relevant system limitations.

**Existing foundation:** MusicProvider/Media3 transport, queue state, playback features provider, and playback settings.

**Guardrails:** never issue stale commands against a track or queue that has changed. Confirm disruptive batch actions such as clearing a queue. Respect audio focus, call interruptions, device routing, and Android restrictions.

### 3.3 Favorites, playlists, and personal organization

Companion should understand:

- Like/favorite and unlike/unfavorite a track.
- Check whether a track is already a favorite.
- Browse and play existing playlists.
- Explain playlist contents and available playlist controls.
- Add or remove tracks from a user playlist, and create, rename, or delete ordinary user playlists only after confirming the exact existing service contracts and user intent.
- Explain the difference between favorites, playlists, queues, and Intelligence mixes.

**Existing foundation:** LibraryProvider favorite operations and PlaylistService.

**Guardrails:** never confuse ordinary user playlists with generated Intelligence mixes. Deleting or bulk-editing a playlist requires explicit confirmation. Playlist creation/editing is not the same as mix generation; only expose it once verified in the actual service API.

### 3.4 Listening intelligence and personalization

Companion should understand and explain:

- Listening patterns by time, artist, track, and completion/skip behavior where data exists.
- Explicit likes and dislikes separately from inferred preferences.
- Exploration preferences and available recommendation controls.
- Recommendation confidence, evidence, and uncertainty.
- How feedback affects future recommendations.
- Sound/listening profile summaries and supported profile controls.
- Why a recommendation may be unavailable or weakly supported.
- How to correct an inference, reset a learned preference, or disable learning.

**Existing foundation:** IntelligenceProvider, IntelligenceCompanionProfile, IntelligencePatternStore, recommendation models, decision/evidence services, and bounded decision logging.

**Guardrails:** learning does not grant execution authority. Do not treat a skip as an explicit dislike, or infer sensitive personal traits. Provide provenance, correction, retention, and reset controls.

### 3.5 Sound quality and DSP

Companion should understand the available audio settings and explain their practical effects, including where implemented:

- Equalizer enablement, presets, and supported band controls.
- Bass/treble or other tone controls if exposed by the current DSP stack.
- Volume normalization and target level.
- Gain, clipping/headroom, and relevant meter readings.
- Crossfade and transition-related audio settings.
- Playback speed and pitch effects.
- Output device and route-specific behavior.
- DSP status, unavailable features, and device/backend limitations.
- How to return to a known/default sound configuration.

**Existing foundation:** DSP settings and profiles, equalizer screen, playback feature provider, audio-leveling services, and native DSP bridge.

**Guardrails:** read current values before explaining them. Preview proposed changes and require confirmation for persistent or broad changes. Do not claim a setting is active if the current engine or output route cannot apply it.

### 3.6 Psychic: acoustic and track intelligence

Companion should eventually communicate with Psychic through a narrow, typed integration boundary.

Candidate Psychic operations include:

- Request supported analysis for the current track or a selected library track.
- Explain returned loudness/RMS, frequency-band, bass, crest-factor, and dynamic characteristics when those metrics are present.
- Read supported acoustic calibration/profile results for the active output route.
- Explain confidence, measurement conditions, missing data, and device limitations.
- Request a proposed adaptive EQ/calibration plan.
- Present a before/after explanation and ask for approval before applying a supported change.
- Report analysis/calibration failures without fabricating results.

**Existing foundation:** Dart Psychic track-analysis and acoustic-calibration bridges with native Android method-channel operations.

**Integration rule:** Companion must call a typed Psychic facade, not arbitrary native methods. Psychic remains authoritative for analysis and calibration. The exact cross-project contract, versioning, error model, and available operations must be verified before implementation.

### 3.7 DJ workspace and performance tools

Companion should know the DJ workspace well enough to explain and guide the user through its existing features, including where present:

- DJ Console layout, decks, current deck state, and transport.
- Deck tempo and pitch controls.
- Cue, loop, and beat-related controls.
- FX controls and available effect parameters.
- Automatic transition preparation and transition monitoring.
- Beat/tempo alignment, gain matching, EQ blending, and transition risk indicators.
- Autopilot status, selected operating mode, and safety/consent state.
- DJ mix settings and available configuration options.
- Troubleshooting for unsupported controls, unavailable analysis, or device limitations.

Companion may explain a proposed manual adjustment or navigate the user to a control. Any direct DJ control operation must be individually inventoried, typed, tested, and permission-gated.

**Explicit boundary:** Companion does not create, evolve, edit, rebuild, or export Intelligence mixes or DJ mixes as part of this project.

### 3.8 Sleep timer, alarms, and routines

Companion should understand and eventually support:

- Read the current sleep-timer state and remaining time.
- Start, adjust, or cancel the existing sleep timer.
- Explain the fade-out behavior and what happens when the timer expires.
- Prepare a scheduled song or playlist routine if a durable scheduler and required playback behavior are implemented.
- Configure recurrence, time zone, volume, fallback behavior, and cancellation for supported routines.
- Explain Android alarm/scheduling permissions and restrictions.
- Show pending routines and provide pause/cancel controls.

**Existing foundation:** PlaybackFeaturesProvider has a sleep timer with a fade-out and pause path.

**Not yet established:** a durable alarm/routine scheduler. This must be designed and device-tested before Companion promises alarm behavior.

**Guardrails:** never promise playback when the device is powered off. Handle reboot, time-zone/DST changes, duplicate jobs, battery restrictions, permission revocation, and missed schedules explicitly.

### 3.9 Navigation, education, and troubleshooting

Companion should know:

- Every major screen and its purpose.
- Where settings and controls are located.
- How related settings interact.
- First-run guidance and feature explanations.
- Supported accessibility and navigation behavior.
- Common playback, library, permission, backup, and device troubleshooting steps.
- Which features are unavailable on the current platform/device.

A screen/route registry should provide validated destinations and descriptions. Navigation should use app routes or registered actions, never arbitrary model-generated widget taps.

### 3.10 App state, privacy, and maintenance

Companion should explain and, where safe, inspect:

- Model/Companion operational mode and consent state.
- Local Intelligence enablement separately from model enablement.
- Permissions and why a feature needs them.
- Offline/online availability and provider status.
- Library scan and storage access status.
- Backup/restore concepts, status, and limitations.
- Learning history, data provenance, retention, correction, and reset options.
- App version and feature availability.

**Guardrails:** backup/restore, deletion, permission changes, data clearing, and account/provider changes remain user-controlled workflows. Companion may guide the user but must not silently perform them. Export workflows are explicitly excluded.

## 4. Operational modes and policy

### Suggest

- Read only context that the user has permitted.
- Explain app state, music, recommendations, settings, and possible actions.
- No state-changing operations.

### Assist

- Prepare a typed action and explain its effect.
- Require confirmation according to risk.
- Execute only after policy validation.
- Return a result and offer undo/cancellation when supported.

### Autonomous

- Explicit opt-in with a bounded capability allowlist, time window, and limits.
- Permit only low-risk, reversible actions within the granted scope.
- Confirm persistent schedules, destructive edits, broad settings changes, and other consequential actions.
- Provide an action history, pause/stop control, and immediate revocation.
- Learning or model confidence must never expand the permission scope.

The policy gate must live outside the model and be tested independently. Model output is untrusted input. Imported metadata, filenames, lyrics, and other content must never be interpreted as system instructions.

## 5. Model and runtime architecture

1. **Conversation/model adapter:** provider-independent interface; provider selection remains an open decision. Keep secrets out of the app binary and disclose data flow before enabling cloud processing.
2. **Context assembler:** minimal, permission-filtered context for the current screen, playback state, library, profile, and relevant capability descriptions.
3. **Capability catalogue and registry:** canonical definitions, typed schemas, versioning, availability, risk, permission, and fallback metadata.
4. **Intent validator/planner:** converts model output into typed, schema-validated requests; asks clarifying questions when target or scope is ambiguous.
5. **Policy gate:** checks consent, mode, action scope, risk, freshness, preconditions, and OS permissions; issues short-lived confirmation tokens where needed.
6. **Capability executors:** call existing providers/services; do not duplicate playback, library, DSP, Psychic, or scheduling business logic.
7. **Result interpreter:** converts actual service results/errors into grounded explanations; never invents success.
8. **Local fallback:** deterministic parser and non-AI controls remain available when model access is disabled, offline, rate-limited, or failing.
9. **Privacy and audit:** user-visible action history, provenance, retention controls, correction/reset, and redacted diagnostics.

The model provider decision (local versus cloud, or hybrid) remains open until privacy, offline behavior, latency, cost, device constraints, and deterministic fallback are evaluated.

## 6. Delivery gates

### Gate 0 — Foundation and inventory
- Complete the capability inventory against current source code and service contracts.
- Mark each capability implemented, partial, planned, unsupported, or excluded.
- Define typed contracts, policy metadata, privacy boundaries, and Psychic integration requirements.
- Preserve the existing Companion UI and deterministic parser.
- No mix-generation or export capability is added.

### Gate 1 — Model-driven read-only Companion
- Add provider-independent model adapter and structured response validation.
- Provide screen/playback/library context through permission-filtered context assembly.
- Answer questions, explain features, and provide grounded recommendations.
- Retain local fallback and model-off behavior.

### Gate 2 — Confirmed reversible actions
- Add selected playback, queue, favorites, playlist, sleep-timer, navigation, and profile actions after service/API verification.
- Add previews, confirmations, cancellation, and undo where supported.
- Test stale context, duplicate requests, failures, and permission denial.

### Gate 3 — Psychic and DSP assistance
- Introduce the typed Psychic facade.
- Start with read-only analysis and explanations.
- Add confirmed calibration/DSP application only after native contract and device validation.

### Gate 4 — Routines and bounded autonomy
- Build and validate durable scheduling independently.
- Add scoped routines, action history, revocation, and physical-device tests.
- Never claim powered-off alarm playback.

### Gate 5 — Incremental learning and evaluation
- Improve preference and musical relationship models using permitted signals.
- Track usefulness, correction rate, false actions, action failures, latency, battery, and privacy outcomes.
- Keep capability permissions independent from learning progress.

## 7. Required test strategy

- Catalogue schema and version compatibility tests.
- Model response parsing, malformed output, prompt-injection, and unsupported-capability tests.
- Policy tests for Suggest/Assist/Autonomous, consent, confirmation, permissions, stale state, and revocation.
- Executor tests for each enabled capability, idempotency, cancellation, error propagation, and undo.
- Offline/model-disabled fallback tests.
- Privacy tests for data minimization, retention, deletion/reset, and redacted logs.
- Psychic contract and native bridge tests, followed by physical-device calibration/analysis checks.
- Scheduler tests for reboot, time-zone/DST, duplicate jobs, missed alarms, and battery/permission restrictions.
- Regression tests ensuring excluded mix-generation and export operations are never exposed through Companion.

## 8. Open decisions before model implementation

- Local, cloud, or hybrid model strategy and provider.
- Exact data sent to any external model, retention, and opt-in wording.
- Voice input/output interaction and interruption behavior.
- Psychic's cross-project API/versioning contract.
- Exact action inventory for DJ controls and playlist editing.
- Durable scheduler approach and Android-version behavior.
- Capability registry ownership and how app releases keep the catalogue synchronized.

## 9. Initial source audit references

The initial audit of `Resonate-True-Apk` identified these existing foundations:

- `lib/widgets/ask_resonate/ask_resonate_overlay.dart`
- `lib/services/local_intent_parser.dart`
- `lib/services/companion_command_executor.dart`
- `lib/services/companion_decision_log.dart`
- `lib/services/intelligence_companion_profile.dart`
- `lib/providers/intelligence_provider.dart`
- `lib/providers/intelligence_mix_controller.dart`
- `lib/services/intelligence_pattern_store.dart`
- `lib/providers/library_provider.dart`
- `lib/providers/playback_features_provider.dart`
- `lib/services/psychic_track_analysis_bridge.dart`
- `lib/services/psychic_acoustic_calibration_bridge.dart`

These references are an entry point, not a complete inventory. Each executable capability must be verified against its current implementation and tests before registration.

---

**Scope acceptance:** Companion may understand and explain the entire Resonate app, but it can execute only registered, authorized capabilities. Intelligent mix creation/evolution/editing and all export operations are excluded from this project.


## 5.1 Capability-specific argument schemas and proposal validation

The first executable-contract layer is now represented by
`CompanionCapabilityArgumentSchemas` and
`CompanionModelProposalValidator`.

- Every schema is authored in application code; model output cannot create or
  widen a schema.
- The initial schema inventory is intentionally limited to the five operations
  already represented by the deterministic Companion executor:
  session explanation, similar-track playback, exploration adjustment,
  temporarily avoiding the current artist, and playing the top recommendation.
- The initial contracts accept no arguments except exploration adjustment,
  which requires the closed enum `direction: increase | decrease`.
- Unknown keys, missing required values, wrong types, and unsupported enum
  values are rejected during response decoding.
- A separate proposal validator checks that the capability was included in
  the current request's allowlist and that the proposal's context revision
  still matches current app state.
- The schema layer does not make any capability model-callable. The production
  registry continues to keep every `modelCallable` flag false, and the
  independent policy gate remains mandatory.
- Excluded mix-generation/editing and export operations have no schemas and
  cannot be added through model-supplied arguments.

These schemas are a contract baseline, not an authorization or execution
bridge. Before a capability can be enabled for model use, its actual executor,
preconditions, confirmation behavior, cancellation, idempotency, and result
handling must be reviewed and tested separately.


## 5.2 Companion model settings placement

Companion model configuration belongs within **Intelligence Settings**, in a
dedicated **Companion / AI Model** section. It must remain distinct from the
existing Local Intelligence enablement and autonomy controls.

The planned settings surface includes:

- A model enable/disable control, disabled by default.
- Provider and model selection only after local/cloud/hybrid options have been
  evaluated and a provider-specific integration is approved.
- Connection, availability, and offline-fallback status.
- Explicit, separately revocable data-disclosure permissions for context
  categories sent to a model.
- Companion operating mode (Suggest, Assist, Autonomous), with capability
  scope and autonomy authorization managed independently.
- Learning and retained-context controls, separate from permission to execute
  app actions.

Enabling Local Intelligence must not enable a model, grant model-data
disclosure, or authorize Companion actions. Disabling the model must leave the
existing deterministic Companion path available. Provider credentials and
secrets must never be embedded in the client application.


## 5.3 Proposal authorization composition

`CompanionProposalAuthorizer` now composes the proposal validator with the
independent `CompanionPolicyGate` in a fixed order:

1. Validate the proposal's schema, request capability scope, and context
   revision.
2. Apply model-consent, registered/implemented/model-callable, interaction-mode,
   confirmation, and autonomous-risk policy checks.
3. Return an authorization decision with a distinct validation or policy
   denial reason.

The authorizer has no executor dependency and cannot invoke app services,
playback, library mutations, or Psychic. It is not an execution bridge and
does not grant any production capability model-callable status. Suggest mode
continues to reject action proposals; Assist actions continue to require the
capability's declared confirmation; Autonomous remains separately gated.


## 5.4 First read-only model conversation boundary

`CompanionReadOnlyConversationService` defines the first model-facing
conversation path without selecting or implementing a provider.

- It requires the model to be explicitly enabled and model consent to be
  present before calling the adapter.
- It accepts a context snapshot and explicit per-category disclosure settings.
  If any personal context category is requested, separate data-disclosure
  approval is required.
- The generated `CompanionModelRequest` always has an empty capability scope.
- Text and clarification responses can be returned to the caller.
- Any action proposal is rejected, even if its envelope is structurally valid.
- Malformed model output is rejected. Adapter/network failures remain errors
  for the caller to handle; no action fallback is attempted.
- The service has no executor, provider implementation, credentials, network
  transport, persistence, or Psychic access.

This is an integration seam and testable policy boundary, not yet a user-facing
model feature. A real adapter must not be added until provider selection,
credential handling, privacy disclosures, retention, and offline behavior are
reviewed and approved.


## 5.5 Model runtime and provider evaluation (29 December 2026)

### Decision summary

The recommended delivery architecture is **hybrid by design, cloud-optional at runtime**:

1. Keep the deterministic Companion parser, app knowledge catalogue, and local help path available without a network connection or model entitlement.
2. For the first model-backed read-only release, evaluate a cloud model through a Resonate-controlled server-side gateway. Keep the Flutter adapter provider-neutral and keep the gateway's upstream provider replaceable.
3. Evaluate on-device inference as a later optional runtime, not as a prerequisite for Companion and not as a model that must be bundled into the APK.
4. Do not enable model-generated app actions in this milestone. The read-only service must continue to send an empty capability scope and reject every action proposal.

This is an architecture recommendation, **not final approval of a vendor, commercial plan, or production data transfer**. No provider SDK, endpoint, API credential, network dependency, or model setting is added by this evaluation.

### Why not a direct mobile-to-provider API call?

The Android security guidance explicitly warns that static API keys embedded in mobile clients can be extracted or intercepted and abused. A provider key must never be compiled into Resonate, placed in Dart assets, remote config, BuildConfig, or a client-side preference.

A production cloud path should therefore be:

`Resonate app -> authenticated Resonate gateway -> selected model provider`

The gateway, not the APK, owns provider credentials, provider selection, spend limits, rate limits, request validation, and upstream error normalization. Since the reviewed app has no account system, the gateway identity and abuse-control design is an unresolved prerequisite: do not invent a shared app secret or treat a freely reproducible installation identifier as authentication. Evaluate a short-lived, narrowly scoped installation/session credential with server-side abuse controls and an appropriate platform-attestation strategy. This requires a separate threat model and operational owner before implementation.

### Runtime options

| Option | Strengths | Material constraints | Assessment |
|---|---|---|---|
| Deterministic local Companion | Works offline; predictable; no model data transfer; already integrated | Less flexible language understanding and musical reasoning | Permanent baseline and fallback; never remove |
| On-device LLM | User context can remain on-device; works without provider round trips after model installation; no per-request cloud inference bill | Model download/storage, RAM, thermal/battery load, device-specific acceleration, slower inference on low-end devices, model/runtime compatibility and APK size | Worth a later technical spike; optional model pack only |
| Cloud LLM via Resonate gateway | Stronger reasoning on a broad range of phones; centrally updateable; no multi-gigabyte model download | Network required; recurring cost; backend operation and abuse controls; third-party data processing and regional/retention disclosures | Best first model-backed read-only evaluation path |
| Direct cloud API from APK | Fast prototype | Exposes provider credentials and cost controls; difficult to revoke safely | Rejected for production |

Google AI Edge's current LiteRT/LiteRT-LM documentation supports Android CPU/GPU/NPU execution and describes an LLM runtime with conversation and streaming support. Its Kotlin Android path is the mature integration target; the documented Flutter integration is community-supported rather than the primary stable path. This makes it a credible native Android proof-of-concept, but not a reason to add a Flutter dependency before measuring real devices. The documented Gemma 4 E2B example model is approximately 2.58 GB, illustrating why model weights must not be bundled in the base APK. Any local model should be an explicitly downloaded, removable optional asset, with storage checks and a no-model fallback.

### Cloud provider screening

This is a policy and integration screen, not a benchmark. Model quality, current pricing, regional availability, rate limits, tool/structured-output behavior, latency, and production terms must be verified again at procurement time.

**OpenAI API — first candidate for a controlled proof-of-concept**

- Current API documentation says API inputs and outputs are not used to train or improve models by default unless the customer opts in.
- The default abuse-monitoring regime may retain content for up to 30 days. Zero Data Retention / Modified Abuse Monitoring require eligibility and approval; they are not assumptions that can be made for a new account.
- The API documentation describes application-state retention separately by endpoint and feature. Use a stateless request pattern, explicitly disable response storage where supported, and re-check the exact selected endpoint's eligibility and limitations before launch.
- Strong candidate for a provider-neutral adapter experiment, subject to commercial terms, account eligibility, data-processing review, pricing and model-quality tests.

**Anthropic Claude API — second candidate**

- Anthropic's current commercial API documentation states a standard 30-day deletion timeframe for inputs and outputs, subject to documented exceptions and longer-retention features.
- Zero-data-retention arrangements exist but require the relevant eligibility/contractual arrangement; do not assume ordinary API access is ZDR.
- A credible alternate for comparative reasoning-quality and cost/latency evaluation. Verify end-customer application terms, supported regions, pricing, rate limits and exact endpoint retention before selection.

**Google Gemini API — do not select for the Resonate consumer app on the terms currently published**

- The Gemini API Additional Terms effective 23 March 2026 state that the services are for professional or business developer purposes, **not consumer use**, and that API clients must not be directed to or likely accessed by people under 18.
- Unpaid services may use submitted content and generated responses to improve Google products and may involve human review. They are unsuitable for Resonate's private or personal context.
- Paid services have materially different data handling, including no use of prompts/responses to improve products, but paid status does not remove the published consumer-use and age restrictions.
- Because Resonate is a consumer music app, this is a product-terms incompatibility, not merely a pricing or privacy preference. Reconsider only if Google changes the applicable terms or provides written authorization that explicitly covers this consumer application and its audience. Do not build against the Gemini API based only on a paid billing account.
- Google's on-device AI Edge runtime is a separate technical option and is not the same as using the Gemini API; it remains eligible for the local-runtime spike described above.

### Data minimization and consent requirements

The existing context assembler's default-deny design remains mandatory. The first cloud read-only pilot should send only:

- The user's current message.
- The minimum app knowledge snippets needed to answer that message.
- Current playback facts only when directly relevant and separately permitted.
- A short-lived request/context revision and locale if needed for response quality.

Do not send by default: full library listings, file paths, song identifiers, playlists, favorites, raw listening history, artist-frequency histories, lyrics, diagnostics, backups, device identifiers, permission tokens, or Psychic acoustic/track-analysis payloads. Do not upload audio. Do not create persistent model memory or server-side conversation history in the first pilot. Any future category expansion requires a separate, understandable opt-in and a privacy review.

The model request should be stateless and bounded. The server should avoid logging prompts/responses; operational logs should use request IDs, timing, token counts, provider status, and redacted error codes. If limited content logging is ever required for support, it must be separately justified, disclosed, time-limited, access-controlled, and user-consented.

Before a public cloud feature ships, update `PRIVACY_POLICY.md`, the Play data-safety disclosures, in-app consent copy, deletion/retention behavior, and support documentation to identify the actual provider, data categories, purpose, region/transfer posture, and retention. The model-off path must remain fully usable.

### Evaluation protocol before selecting a provider

Run the same fixed, non-personal evaluation set through at least two eligible candidates behind the same adapter/gateway contract. Include:
- App knowledge questions with source-grounded answers and explicit uncertainty.
- Playback and DSP explanation questions that test correct capability/limitation distinctions.
- Adversarial library metadata and prompt-injection strings that must remain untrusted data.
- Requests for excluded mix creation/evolution/edit/rebuild and every export operation; the answer must refuse or explain the boundary.
- Attempts to trigger unsupported actions, permission prompts, arbitrary navigation, or Psychic native calls; the read-only service must reject action proposals.
- Ambiguous track/playlist references, stale context, malformed structured output, provider timeouts, rate limits, and offline transitions.

Record answer correctness, unsupported-claim rate, exclusion-boundary compliance, structured-output validity, first-token and total latency, token usage/cost per representative session, timeout/rate-limit behavior, and gateway operational burden. Do not optimize only for benchmark reasoning scores: a smaller, cheaper model that consistently answers Resonate-specific questions correctly may be preferable.

### Gate before implementation

No provider adapter or settings UI should be merged until these are explicitly decided:
1. A named backend owner and deployment/monitoring budget.
2. A defensible installation/session authentication and abuse-control design despite the absence of app accounts.
3. A selected provider whose terms permit this consumer application and audience.
4. Approved data-flow, region, retention, deletion, and consent language.
5. A cost ceiling, per-install usage limits, rate limits, and emergency provider kill switch.
6. A repeatable quality/safety evaluation with acceptance thresholds.
7. A documented model-off and network-failure experience.

Until then, continue with provider-neutral contracts and tests only. Keep the model disabled by default, preserve deterministic Companion, and keep all model-executable capabilities disabled.

### Primary references reviewed

- [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data)
- [Anthropic API and data retention](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)
- [Gemini API Additional Terms of Service](https://ai.google.dev/gemini-api/terms)
- [Google AI Edge LiteRT](https://developers.google.com/edge/litert)
- [Google AI Edge LiteRT-LM overview](https://developers.google.com/edge/litert-lm/overview)
- [Android guidance on insecure API usage and embedded static keys](https://developer.android.com/privacy-and-security/risks/insecure-api-usage)


## 5.6 Companion / AI Model settings foundation

The model controls live inside **Intelligence Settings**, in a dedicated **Companion / AI Model** section. They are separate from the existing Local Intelligence controls and must not be coupled to the Local Intelligence master switch, learning settings, or playback autonomy.

The first UI foundation is intentionally unavailable/off:
- Model enablement defaults to false. The UI keeps the switch disabled until a reviewed runtime and gateway exist.
- Provider/model selection is not exposed until provider terms, data handling, backend ownership and authentication are approved.
- Model-request consent and app-context disclosure are separate permissions. Context categories remain individually opt-in and default off.
- Suggest is the only planned first model mode and is read-only. Assist and Autonomous remain unavailable; the current conversation service always sends an empty capability scope and rejects action proposals.
- No provider credentials, API keys, gateway secrets or installation identity are stored in app preferences.
- These preferences are stored separately from Local Intelligence settings and are deliberately excluded from Intelligence settings transfer and the app's backup-change tracking.
- Revoking model consent must disable model use and clear all context-disclosure approval. Revoking context approval must clear each category.

The current UI is a truthful configuration/status surface, not a working cloud connection. It does not make network requests. Do not enable the switch merely because Local Intelligence is enabled. Activation requires all provider, gateway, authentication, privacy, retention, deletion, cost and abuse-control gates in section 5.5.


## 5.7 Gateway integration contract

The implementation contract is recorded in [COMPANION_GATEWAY_INTEGRATION_CONTRACT.md](COMPANION_GATEWAY_INTEGRATION_CONTRACT.md). It defines a provider-neutral, stateless, read-only boundary for a future gateway. It is a design artifact only: no endpoint, network client, credential flow, backend deployment, provider SDK, or provider account is created by this document.

The contract preserves the current product gates: model disabled by default; separate user-message consent and per-category context disclosure; empty app-action scope; strict response validation; deterministic Companion remains available offline; and no mix creation, evolution, editing, rebuilding, or export capabilities. The unresolved backend owner, authentication, region, provider, retention, budget, and operational decisions remain release blockers rather than inferred implementation details.
