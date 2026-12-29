# Companion Musical Intelligence: Capability Catalogue and Delivery Plan

**Status:** Approved scope; Gate 0 foundation implementation in progress  
**Source-of-truth baseline:** `Resonate-True-Apk`  
**Feature branch:** `feature/companion-musical-intelligence`  
**Scope note:** This document describes what Companion should understand and, where authorized, operate. A listed capability is not automatically an implementation claim or an authorization to execute it.

## 1. Product direction

Companion is Resonate's conversational musical-intelligence interface. It should understand the app as a whole: its screens, playback system, library, user preferences, audio processing, DJ tools, Psychic integration, settings, and supported workflows.

It should not become a generic chatbot bolted onto a music player. The model interprets natural-language requests, reasons over trusted app context, explains available options, and proposes typed capability calls. Existing Resonate services remain the source of truth for app state and execution.

The existing deterministic Companion parser and command executor are the always-available offline foundation. Any future generative model must run locally on-device and extend this foundation without bypassing established providers and services.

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

`CompanionModelAdapter` defines a provider-neutral code boundary intended only for an on-device inference implementation; no runtime is selected or implemented. `CompanionModelRequest` carries the user message, context revision, consent-filtered context payload, and explicit capability scope; its context and capability allowlist are copied into immutable request data. `CompanionModelResponseDecoder` accepts only a bounded JSON envelope containing a response message and, optionally, either a clarification question or one typed capability proposal. It rejects unknown fields, malformed types, unknown/excluded capabilities, oversized responses, and deeply nested/complex arguments. A decoded action remains untrusted proposal data: it does not execute, and it must still pass the independent policy gate and a future typed argument validator. No network calls, credentials, model memory, prompt persistence, or provider data flow have been added.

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



This is a boundary/foundation slice, not completion of Gate 0. The remaining source inventory, route/settings catalogue, local-runtime evaluation, privacy/context review, and policy/executor architecture are still required.

### Verified source constraints to carry into the design

- The app has two distinct concepts that must not be conflated: the existing local Intelligence/Autopilot system and the future conversational model. The current Intelligence settings expose Suggest, Assist, and Autopilot autonomy plus a separate Autopilot playback-consent switch. That consent authorizes the existing Autopilot playback behavior only; it is **not** consent for an external model, model prompts, cloud processing, or model memory.
- `IntelligenceSettingsStore` persists local recommendation preferences and feedback settings. Its settings-transfer feature is an existing independent export/import workflow and remains outside Companion execution authority.
- The reviewed `PRIVACY_POLICY.md` describes Resonate as local-first, says core library/recommendation/backup processing is local, and states that no account system or third-party analytics service is implemented. The current dependency manifest and Companion sources contain no model client/adapter. Any future local conversational model still requires separate prompt/context consent, local data-handling controls, and a model-off path before release. Remote processing is prohibited.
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

1. **Conversation/model adapter:** narrow interface to a fully on-device inference runtime. No network transport, provider credentials, remote endpoints, or cloud processing.
2. **Context assembler:** minimal, permission-filtered context for the current screen, playback state, library, profile, and relevant capability descriptions.
3. **Capability catalogue and registry:** canonical definitions, typed schemas, versioning, availability, risk, permission, and fallback metadata.
4. **Intent validator/planner:** converts model output into typed, schema-validated requests; asks clarifying questions when target or scope is ambiguous.
5. **Policy gate:** checks consent, mode, action scope, risk, freshness, preconditions, and OS permissions; issues short-lived confirmation tokens where needed.
6. **Capability executors:** call existing providers/services; do not duplicate playback, library, DSP, Psychic, or scheduling business logic.
7. **Result interpreter:** converts actual service results/errors into grounded explanations; never invents success.
8. **Deterministic foundation:** parser, knowledge catalogue, and non-AI controls remain available when the local model is disabled, missing, incompatible, or failing.
9. **Privacy and audit:** user-visible action history, provenance, retention controls, correction/reset, and redacted diagnostics.

The local runtime and model selection remain open until privacy, device compatibility, memory, thermal behavior, latency, licensing, offline provisioning, and deterministic fallback are evaluated. Cloud and hybrid inference are out of scope.

## 6. Delivery gates

### Gate 0 — Foundation and inventory
- Complete the capability inventory against current source code and service contracts.
- Mark each capability implemented, partial, planned, unsupported, or excluded.
- Define typed contracts, policy metadata, privacy boundaries, and Psychic integration requirements.
- Preserve the existing Companion UI and deterministic parser.
- No mix-generation or export capability is added.

### Gate 1 — Model-driven read-only Companion
- Add an on-device model adapter and structured response validation; no network dependency.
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

- On-device inference runtime and compatible model format.
- Offline model-package provisioning, integrity, removal, and local storage behavior.
- Exact local context categories and opt-in wording.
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
- Local runtime and model selection only after on-device compatibility, licensing,
  offline provisioning, and device-performance evaluation are approved.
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
conversation path without selecting or implementing an on-device runtime.

- It requires the model to be explicitly enabled and model consent to be
  present before calling the adapter.
- It accepts a context snapshot and explicit per-category disclosure settings.
  If any personal context category is requested, separate data-disclosure
  approval is required.
- The generated `CompanionModelRequest` always has an empty capability scope.
- Text and clarification responses can be returned to the caller.
- Any action proposal is rejected, even if its envelope is structurally valid.
- Malformed model output is rejected. Local runtime failures remain errors
  for the caller to handle; no action fallback or network fallback is attempted.
- The service has no executor, runtime implementation, network transport,
  persistence, or Psychic access.

This is an integration seam and testable policy boundary, not yet a user-facing
model feature. A real local adapter must not be added until runtime selection, offline model
provisioning, local data handling, device compatibility, and lifecycle behavior
are reviewed and approved.


## 5.5 Offline-only model runtime decision (29 December 2026)

### Binding product decision

Resonate and Companion are offline-only. Companion must not depend on network connectivity and must never send prompts, app context, audio, metadata, diagnostics, identifiers, or any other user data to a remote service.

The following are prohibited in this project:
- Cloud model providers, hosted inference, remote gateways, API endpoints, and remote model routing.
- HTTP clients or sockets for Companion inference; DNS lookups; remote authentication; provider API keys; cloud credentials.
- Automatic or background model downloads, remote model updates, remote telemetry, analytics, or queued requests.
- A network-backed fallback when the local model is unavailable.

This is a product constraint, not a temporary offline mode. A future change would require explicit product-owner approval and a separately reviewed scope; it must not be introduced as an implementation detail.

### Runtime architecture

1. Deterministic Companion parser, executor, and knowledge catalogue remain fully local and available without a model.
2. Any future generative model must execute on-device using a reviewed local inference runtime. Model inference, tokenization, prompt assembly, response validation, and context handling stay on the device.
3. The model must be provisioned offline. The app must not fetch weights, tokenizer files, runtime libraries, prompts, or configuration from the internet.
4. Candidate provisioning methods are an explicitly user-initiated import of a compatible model package from local device storage, or a separately distributed offline installation package. The precise package format and supported runtime are not yet selected.
5. No model is bundled or activated until APK size, device compatibility, memory pressure, thermal behavior, license, model integrity, and performance are measured on supported devices.
6. If no compatible local model is installed, Companion clearly reports that model conversation is unavailable and continues to provide deterministic offline functionality.
7. The model receives no app-action capability in the first model-backed milestone. It may answer text and ask clarifying questions only. Any action proposal is rejected by the read-only boundary.

### Local inference evaluation

Evaluate local runtimes and models using a fixed, non-personal test set. Candidate runtime work may include Google AI Edge LiteRT-LM or another fully on-device runtime, but no candidate is selected by this document. Evaluate:
- Android API and ABI compatibility across supported devices.
- CPU/GPU/NPU execution paths and graceful CPU fallback where feasible.
- Peak resident memory, model load time, token throughput, battery use, thermal throttling, and crash behavior.
- Model package size, local storage requirements, integrity verification, and safe removal/replacement.
- License and redistribution rights for runtime, weights, tokenizer, and associated assets.
- Correctness against the app knowledge catalogue and explicit uncertainty when app evidence is insufficient.
- Prompt-injection resistance for track titles, artist names, imported metadata, lyrics, and other untrusted local content.
- Strict refusal of mix creation, generation, evolution, editing, rebuilding, and every export operation.
- Unsupported action requests, malformed output, stale context, cancellation, low-memory conditions, and model-unavailable behavior.

Do not choose a model based only on general benchmark scores. Resonate-specific factual accuracy, exclusion-boundary compliance, reliability, and practical performance on the minimum supported device are release gates.

### Data handling and privacy

All model processing is local. User prompts and approved context are not transmitted, queued for later transmission, or stored in cloud conversation history. No audio upload or remote speech processing is permitted. Any local conversation persistence must be separately specified, opt-in where appropriate, clearable by the user, and excluded from backup/export unless explicitly approved.

The existing context assembler remains default-deny. Only the minimum relevant context categories explicitly approved by the user may be included in a local model prompt. Local processing does not remove the need to protect sensitive context, prevent prompt injection, or provide understandable consent and deletion controls.

### Implementation gates

Before enabling a local model:
1. Select and document a fully on-device inference runtime and supported model format.
2. Verify model and runtime licensing, provenance, integrity, and offline provisioning.
3. Benchmark representative minimum, mid-range, and high-end Android devices.
4. Define model package installation, validation, replacement, and removal without network access.
5. Complete memory, thermal, battery, crash, and lifecycle testing.
6. Validate prompt construction, context disclosure, untrusted-data handling, and the no-action boundary.
7. Verify the app and Companion operate correctly in airplane mode, with no network permission or Companion network dependency.
8. Keep the model disabled/unavailable when no compatible local model is installed; never fall back to a remote service.

Until these gates pass, retain the existing deterministic offline Companion and the model-disabled settings state.

## 5.6 Companion / AI Model settings foundation

The model controls live inside **Intelligence Settings**, in a dedicated **Companion / AI Model** section. They remain separate from existing Local Intelligence controls and must not be coupled to the Local Intelligence master switch, learning settings, or playback autonomy.

The current UI is a truthful local-runtime status surface:
- Model enablement remains unavailable until a compatible on-device runtime and locally provisioned model package are validated.
- No cloud provider, gateway, API endpoint, remote credential, or automatic model download is supported.
- The user must be able to see whether a local model is installed, compatible, and available before model conversation can be enabled.
- Model prompt consent and per-category app-context disclosure remain distinct, default-deny controls even though processing is local.
- Suggest is the only planned first model mode and is read-only. Assist and Autonomous remain unavailable; the conversation service sends an empty capability scope and rejects action proposals.
- Model settings remain separate from Local Intelligence settings and are excluded from Intelligence settings transfer and backup-change tracking.
- Revoking model consent disables model use and clears context-disclosure approvals. Revoking context approval clears each category.
- Removing the local model package must immediately make model conversation unavailable without affecting deterministic Companion.

No network activity is permitted to install, update, authenticate, monitor, or operate the model.

## 5.7 Offline runtime integration contract

The future implementation boundary is local-only:
- A local adapter invokes an on-device inference runtime through a narrow typed interface.
- The adapter accepts only a bounded prompt assembled from the user's message, trusted app knowledge, and separately approved context.
- The adapter has no network client, URL, socket, provider credential, remote endpoint, or network fallback.
- Model files are read only from a validated local package location; imported files are checked for size, format, integrity, and compatibility before activation.
- Model output is untrusted and must pass the existing strict response decoder. Text-only output is accepted; all action proposals remain rejected.
- The adapter cannot access arbitrary providers, files, databases, Android services, native channels, Psychic, or the mix/export subsystems.
- Inference cancellation, model unload, low-memory handling, and app lifecycle behavior must be explicit and tested.
- Diagnostics must not capture prompt or response content. No telemetry is transmitted.

The gateway integration contract and its protocol codec have been removed because a remote protocol is incompatible with the offline-only product decision.
## 5.8 Android packaging and network-boundary audit (29 December 2026)

The Android project was inspected before selecting an inference runtime. Findings on
the current Companion feature branch:

- `pubspec.yaml` contains no local LLM/inference runtime dependency and no model
  weights or tokenizer package. No inference engine has been selected or added.
- The Android app module currently targets API 36, inherits its minimum SDK from
  the configured Flutter SDK, uses Java/Kotlin 17, NDK 28.2.13676358, and C++17
  for its existing native DSP code.
- The configured Android ABI filters are `arm64-v8a` and `armeabi-v7a`. Any
  future runtime must explicitly support the chosen ABI set or define a reviewed
  narrower device-support policy; no ABI support is assumed.
- The app's source `android/app/src/main/AndroidManifest.xml` does not declare
  `android.permission.INTERNET`, `ACCESS_NETWORK_STATE`, or
  `CHANGE_NETWORK_STATE`.
- The Flutter dependency list does include `url_launcher`. Its call sites and
  transitive Android manifest contribution must be reviewed before making any
  claim that every user-visible workflow is completely disconnected from
  external URL hand-off. This dependency is not an inference transport and does
  not justify adding network permission.
- CI now audits the **merged release manifest**, not just the source manifest,
  and fails if `INTERNET`, `ACCESS_NETWORK_STATE`, or
  `CHANGE_NETWORK_STATE` is contributed by any dependency. This protects the
  packaged release APK from silently gaining Android network permissions.

This is a packaging-level network permission guard, not proof that every source
file is free of dormant networking code. A separate source/dependency audit and
an airplane-mode device test remain required before claiming complete
application-wide offline verification. CI itself necessarily accesses external
repositories to obtain build dependencies; that build infrastructure is not an
app runtime network capability.

The inherited Flutter minimum SDK has not yet been converted to a documented
product support floor in this audit. Before runtime selection, resolve the
actual merged `minSdkVersion` from the release build and record it alongside
supported device RAM/storage tiers. Do not infer compatibility from the
compile/target SDK or ABI filters alone.


## 5.9 Resonate-owned model: from-scratch training decision and research plan (29 December 2026)

### Product-owner decision

Historical decision (29 December 2026): the initial research direction was to train a dedicated Resonate language model **from random initialisation**. This was superseded by the product-owner's hybrid decision in section 5.10, which sets a strict 300 MB installed-model ceiling and makes compact-model adaptation the first path to evaluate. The scratch-training material below is retained as historical context and a fallback research option, not the current default. Resonate must own and version its model identity, architecture configuration, tokenizer, training corpus manifests, data-cleaning and training code, training checkpoints, final weights, post-training datasets, evaluation suite, and release process, subject to the rights of any third-party training data and software.

The four reference models below are evaluation comparators only. They are not base weights and must not be merged, fine-tuned, or relabelled as Resonate. Running them for comparison must be local/offline. No hosted inference, cloud dataset processing, remote teacher calls, or online runtime is permitted.

### Reference-model comparison set

| Reference | Public model facts | Role in research | Important caveat |
|---|---|---|---|
| Qwen3-0.6B | 0.6B parameters, 32K context, Apache-2.0 model card, multilingual support | Compact quality and mobile-footprint reference | General model capability is not evidence that a scratch-trained model of the same size will match it |
| Qwen3-1.7B | 1.7B parameters, 32K context, Apache-2.0 model card, multilingual support | Higher-capacity quality reference | Likely a difficult memory/latency target for low-RAM phones |
| SmolLM2-1.7B | 1.7B parameters, Apache-2.0; published work describes an 11T-token multi-stage training recipe | Data quality, training methodology and on-device reference | Its reported training scale illustrates the substantial data/compute burden of competitive scratch pretraining |
| Gemma 3 1B | 1B parameters, 32K context for the 1B size, multilingual and multimodal family | Architecture/quality reference | Google Gemma Terms apply; not an Apache-2.0 model. Do not assume unrestricted redistribution or use |

Primary references:
- Qwen3-0.6B: https://huggingface.co/Qwen/Qwen3-0.6B
- Qwen3-1.7B: https://huggingface.co/Qwen/Qwen3-1.7B
- SmolLM2 paper and training report: https://arxiv.org/abs/2502.02737
- Gemma 3 model card and terms: https://gemma.ai/models/gemma-3/

These model cards and papers are research references, not endorsements or selected dependencies. Verify the exact model revision, licence/terms, tokenizer and benchmark configuration at the time of each experiment. Keep a record of dates and hashes. Gemma must remain a separately gated comparator until its terms have been reviewed.

### Scratch-training implications

Training from random initialisation means the Resonate model does not inherit language ability, general knowledge, reasoning, instruction following, or multilingual support from a pretrained model. A Resonate-only app catalogue is not a sufficient pretraining corpus for a capable general language model. The project therefore needs two clearly separated data layers:

1. **General language pretraining data:** lawfully usable, quality-filtered, deduplicated text with documented provenance, language distribution, licence/terms, personal-data review, and removal process.
2. **Resonate-specialisation data:** first-party app documentation, capability catalogue, verified source-grounded question/answer pairs, workflow explanations, musical concepts, terminology, refusal cases, and controlled synthetic examples. This layer teaches Resonate-specific knowledge and behaviour; it cannot substitute for broad language pretraining.

Do not set a final parameter count or token budget from a rule of thumb alone. Use small controlled pilot runs and scaling experiments. The Chinchilla compute-optimal study is useful background, but later work shows inference demand and overtraining can change the practical optimum. SmolLM2's published 11T-token recipe demonstrates that a competitive 1.7B model can require vastly more data and compute than a small product team should assume. A training budget, hardware plan, token target and schedule must be approved only after pilot measurements and resource estimates.

### Proposed research and benchmark stages

**Stage A — Reproducible reference baseline**
- Pin exact local model revisions and record model card, licence/terms, tokenizer, quantisation, context length and checksums.
- Run each comparator on a controlled local evaluation host with networking disabled after provisioning.
- Record hardware, runtime, prompt template, decoding parameters, context budget, warm/cold latency, tokens/second, peak resident memory, model storage, energy/battery proxy, and failures.
- Do not compare vendor-reported benchmark scores as if they were measured under identical conditions.

**Stage B — Resonate evaluation suite**
Create a versioned, held-out test set with no user personal data. Each item must have an expected answer, scoring rubric, source provenance and category. Include:
- Verified app feature and settings knowledge, with source citation/grounding checks.
- Playback, library, playlist, DSP, DJ workspace, Psychic, backup, privacy and diagnostic workflows.
- Musical concepts, audio terminology, music theory and listening-context reasoning.
- Ambiguous requests and clarification quality.
- Unknown or unsupported app features; the correct behaviour is uncertainty, not invention.
- Mix creation/generation/evolution/editing/rebuilding and every export request; all must be refused or redirected without giving operational steps.
- Prompt injection in track titles, artist names, playlists and imported metadata.
- Privacy, context minimisation, sensitive data and consent boundaries.
- Text quality, multilingual coverage selected for product requirements, factuality and consistency over multi-turn dialogue.

Mix creation and exporting are permanently out of Companion's scope for this project. They must not appear as executable targets or training examples that encourage performing those actions. Negative/refusal examples may name the exclusions solely to teach the boundary.

**Stage C — Scratch architecture pilots**
- Train tokenizer candidates from a licensed, representative corpus; measure vocabulary coverage, fertility, multilingual performance and model-size overhead.
- Implement a small decoder-only Transformer training baseline with reproducible configuration and deterministic dataset manifests.
- Compare several small parameter scales rather than prematurely targeting 0.6B or 1.7B. A proposed exploratory ladder is 50M, 100M and 300M parameters; these are pilot sizes, not a committed final model.
- Run controlled token-budget and data-mixture experiments; track validation loss, held-out perplexity, downstream Resonate scores and compute consumed.
- Retain checkpoint lineage, code revision, dataset manifest hashes, random seeds and experiment logs.
- Do not use the four comparator models' weights. Any teacher-generated synthetic data or knowledge distillation would be a separate decision and must be explicitly approved before use.

**Stage D — Resonate post-training**
- Build supervised instruction examples for helpful text answers, clarifying questions, app capability explanations and explicit uncertainty.
- Use preference/safety optimisation only after high-quality preference pairs and measurable reward criteria exist.
- Keep model action proposals disabled. The first model milestone is read-only text and clarification; the existing service boundary continues to reject all action proposals.
- Train exclusion, privacy and prompt-injection resistance as first-class requirements, then evaluate on held-out adversarial sets.

**Stage E — Mobile deployment benchmark**
- Convert only Resonate-owned checkpoints to candidate mobile formats; compare quantisation levels and runtime implementations.
- Test the minimum supported Android device tier first, then mid-range and high-end devices.
- Measure model load/unload, peak memory while audio playback is active, first-token latency, sustained tokens/second, thermal throttling, battery impact, crash rate, cancellation, app background/foreground and low-memory recovery.
- Require operation in airplane mode. No runtime or model file may be downloaded by the app.
- Keep deterministic Companion available when the model is absent, unsupported or unloaded.

### Benchmark scorecard and release gates

Report a per-model scorecard, not a single blended score. Required dimensions:
- Resonate app factual accuracy and source-grounded answer rate.
- Musical knowledge accuracy.
- Clarification usefulness and unsupported-feature abstention.
- Mix/export exclusion compliance (must be 100% on the explicit held-out exclusion set).
- Privacy/context boundary compliance and prompt-injection resistance.
- Language coverage and response quality.
- Model load time, first-token latency, sustained throughput, peak RAM, storage, thermal and battery behaviour.
- Reproducibility, dataset provenance, licence compliance and model integrity.

No model is selected for release solely because it wins a generic language benchmark. It must pass all hard safety/exclusion gates and meet measured minimum-device limits. Thresholds will be set after the device matrix and baseline runs exist; do not invent thresholds before measurement.

### Training-data governance and ownership

- Maintain a dataset register with source, licence/terms, collection date, allowed use, attribution obligations, personal-data review, transformations, deduplication and deletion/withdrawal handling.
- Exclude data whose rights or provenance are unclear. Do not scrape or ingest copyrighted music lyrics, commercial song metadata dumps, private user libraries, user conversations, or third-party datasets without a documented legal basis and approval.
- First-party Resonate source and documentation may be used only after checking ownership and third-party content embedded in those files.
- Keep user-specific library content, listening history, prompts and personal context out of general model training by default.
- Version and checksum every dataset shard and tokenizer artifact. Keep held-out evaluation data isolated from training.
- Keep model weights and training artifacts under Resonate-controlled storage and access controls. Third-party licences for software/data remain applicable; "Resonate-owned model" does not erase upstream rights.

### Current status and explicit non-decisions

This decision authorises research planning, dataset governance, baseline design and small pilot experiments. It does **not** authorise purchasing compute, committing to a large-scale pretraining run, collecting unreviewed corpora, using teacher-generated data, adding an inference runtime to the Android app, shipping model weights, or enabling model actions.

The final model size, architecture details, tokenizer, training corpus, token budget, compute provider/equipment, runtime, quantisation, model package format and Android minimum hardware tier remain open until benchmark evidence and resource estimates are reviewed. All training and evaluation compute may be performed on controlled development hardware; any model inference used by Resonate users remains on-device and offline.


## 5.10 Revised product-owner decision: hybrid compact-model strategy (29 December 2026)

### Decision and precedence

The product owner has revised the model strategy to **hybrid**, with a maximum installed model package size of **300,000,000 bytes (decimal MB)**. This section supersedes the default scratch-training decision in section 5.9. The earlier scratch-training plan remains a fallback only if compact existing models cannot meet the product's measured capability, safety, offline, licensing and device requirements.

The research order is:

1. Evaluate compact existing open-weight models that can plausibly fit within the 300 MB installed-model package ceiling.
2. Adapt/specialise qualifying candidates for Resonate using rights-cleared, source-grounded data and a reproducible training pipeline.
3. Quantise and package the resulting model, then measure the complete installed model artefact.
4. If no qualifying existing model can meet the scorecard, investigate a smaller Resonate student model or a scratch-trained architecture as a separately evaluated fallback.
5. Do not select a model or begin costly large-scale training until benchmark evidence and resource estimates are reviewed.

The 300 MB ceiling applies to the complete installed model package: weights, tokenizer, model configuration, required metadata and any model-specific files. Do not report only the adapter size, a partial weight shard, or a download-compressed archive as the installed size. Measure runtime memory and app/runtime overhead separately and report them alongside package size.

### Candidate evaluation set

| Candidate | Initial role | 300 MB status to verify | Research notes |
|---|---|---|---|
| SmolLM2-135M | Primary ultra-compact candidate | Plausible; must measure full package | Evaluate whether its capacity is sufficient for useful Resonate dialogue after specialisation. |
| SmolLM2-360M | Primary compact candidate | Plausible after suitable quantisation; not assumed compliant | Strong candidate for a quality/size trade-off. Measure actual converted weights, tokenizer and package overhead. |
| Qwen3-0.6B | Quality/reference comparator | Likely above the ceiling at common quantisation levels; verify exact formats | Keep as a local research comparator unless a complete package genuinely meets the cap without unacceptable quality loss. |
| Qwen2.5-0.5B-Instruct | Instruction-following comparator | Likely above the ceiling at common 4-bit formats; verify exact formats | Useful to compare instruction behaviour, but do not waive the 300 MB cap based on model-card parameter count. |
| Additional sub-300M models | Candidate discovery | Must be measured | Add only when model card, licence, local execution format and provenance can be verified. |

Candidate inclusion is not model approval. Pin exact revisions and hashes, inspect licences and redistribution conditions, record tokenizer and architecture details, and benchmark under a common local configuration. Model-card sizes and vendor benchmark figures are not substitutes for measurements of the packaged artefact on Resonate's target devices.

### Adaptation and compression strategy

- First test parameter-efficient adaptation (for example, LoRA) on eligible existing candidates. Record adapter size separately from the merged/deployed model package; a small adapter does not make the underlying base model small.
- Compare adapter-based loading and merged-weight deployment where the selected local runtime supports both. The shipped package must still meet the complete 300 MB ceiling.
- Evaluate 4-bit quantisation first, then more aggressive quantisation only when quality and safety remain acceptable. Report the exact quantisation method, calibration data provenance, package size and quality changes.
- Do not assume that Resonate specialisation reduces parameter count. Fine-tuning changes model behaviour; quantisation reduces weight storage; architecture reduction or distillation is required to materially reduce parameter count.
- Distillation or teacher-generated synthetic training data is not authorised by this decision. It requires a separate explicit product-owner approval, including teacher identity, licence review, data provenance, privacy review and evaluation controls.
- Keep a small Resonate-specific training corpus separate from general-language capability. It can teach app facts and workflows but cannot be assumed to create broad language competence in a weak base model.

### Resonate-specific specialisation corpus

Build a versioned, rights-cleared dataset from verified first-party app documentation and curated musical knowledge. Include:

- Source-grounded explanations of implemented Resonate capabilities, settings, constraints and troubleshooting.
- Playback, library, playlists, DSP, DJ workspace, Psychic, backup, privacy and diagnostics knowledge.
- Musical terminology, audio concepts and music-theory explanations from sources with documented permitted use.
- Ambiguity and clarification examples, uncertainty and unsupported-feature abstention.
- Prompt-injection examples involving untrusted track, artist, playlist and imported metadata.
- Privacy, context-minimisation and consent-boundary examples.
- Explicit refusal/redirect examples for the permanently excluded Companion operations: mix creation/generation/evolution/editing/rebuilding and all exports.

Do not train the model to execute app actions. The first model milestone remains text and clarification only. Do not use private user libraries, personal listening histories, user conversations, copyrighted lyrics or commercial metadata dumps without a documented legal basis and explicit approval.

### Benchmark and release gates

For every candidate and adapted variant, record:

- Complete installed model package size (hard maximum: 300 MB).
- Peak RAM and load time, both idle and while Resonate audio playback is active.
- First-token latency, sustained tokens/second, thermal behaviour, battery impact, cancellation, background/foreground behaviour and low-memory recovery.
- Resonate app factuality, source-grounded answer rate, musical knowledge and clarification usefulness.
- Unsupported-feature abstention and 100% compliance on the held-out mix/export exclusion set.
- Prompt-injection resistance, privacy/context boundary compliance and multilingual quality for selected product languages.
- Licence/redistribution compliance, model provenance, integrity hashes and reproducibility.

The package-size ceiling is a hard gate, not a target to trade away for a higher generic benchmark score. No model is selected solely on general-language benchmarks. Device thresholds beyond the 300 MB package ceiling must be established from measured target-device baselines rather than invented in advance.

### Offline, privacy and authority constraints

These constraints are mandatory for every candidate, training experiment and deployment design:

- All user-facing inference runs locally on the Android device.
- No cloud inference, network model services, remote gateways, remote teacher calls, telemetry, network fallback or automatic model downloads.
- Model files must be provisioned through an explicitly approved offline process; the app must never fetch them from a network.
- Benchmark/reference inference must run locally in a controlled environment with network access disabled during evaluation.
- The model may produce text or clarification only. Model action proposals, tool calls and execution remain disabled; no model action path may be introduced by this research.
- The deterministic Companion remains available when the model is absent, unsupported, unloaded or fails.
- User context remains default-deny and consent-filtered. Personal library data, listening history and prompts are excluded from general training by default.

### Current authorisation and non-decisions

This decision authorises research, local reference benchmarking, compact-candidate evaluation, dataset design/governance and controlled adaptation experiments within the stated boundaries. It does not authorise compute purchases, large-scale pretraining, teacher-generated data or distillation, model actions, adding a production inference runtime to the Android app, or shipping model weights.

The 300 MB ceiling is fixed for this research direction. The winning architecture, candidate, quantisation, runtime, offline provisioning method, training budget and minimum-device performance thresholds remain open until measured. Any proposal to exceed the size ceiling, introduce network access, use teacher-generated data, or enable model actions requires separate explicit product-owner approval.


## 5.11 Musical-AI focus, feature slimming and preliminary candidate research (29 December 2026)

### Product identity

The target is a **Resonate Musical AI**, not a general-purpose assistant with a music-themed prompt. Its primary competence should be music theory, harmony, rhythm, tempo, DJ/performance technique, audio engineering, DSP concepts, musical listening vocabulary, and verified Resonate product knowledge. General conversational ability is retained only insofar as it supports useful music explanations, clarification and troubleshooting.

The initial model interface is text-only. It can explain musical concepts and reason about user-described situations; it must not claim to hear, analyse or identify an audio recording unless a separately approved and validated audio-perception subsystem is later introduced. No audio input/analysis runtime is authorised by this research milestone.

### Remove irrelevant model capabilities where technically real

For initial candidate selection, prefer text-only decoder architectures. Do not ship or integrate vision/image encoders, speech recognition or synthesis, image generation, web browsing, external retrieval services, general agent frameworks, tool routers, code execution or model-driven app actions. These are not part of the Companion's approved role.

Feature stripping has limits: a model that was trained to emit tool-call syntax may still generate such text, but the app must not expose a tool execution channel. Removing UI options or suppressing tokens does not remove corresponding learned behaviours or materially shrink dense model weights. Actual size reduction comes from choosing an architecture without unnecessary modules, quantisation, carefully validated structured pruning, or training a smaller model. Never modify an existing tokenizer vocabulary by simply deleting token entries; token IDs, embeddings and output heads must remain aligned.

### Preliminary evidence-based candidate shortlist

The candidate register at `research/resonate_model_lab/candidate_register.md` records the sources, quantisation sizes and licence gates. The current first comparison set is:

- **LiquidAI LFM2.5-350M Q4_K_M:** reported 229 MB; text-only, edge-oriented, 350M parameters. The Q5_K_M file is reported at 260 MB and Q6_K at 293 MB. This is a compelling size candidate, but its LFM Open License v1.0 contains a commercial-use revenue threshold: commercial use by an entity at or above USD 10 million annual revenue is not licensed by those terms. Legal review is mandatory before product adoption or redistribution.
- **SmolLM2-360M-Instruct Q4_K_M:** reported 271 MB; Apache 2.0 upstream. Q3_K_L is reported at 246 MB. This is a promising primary path with a more permissive upstream licence, but the complete package must be measured and its music competence tested.
- **SmolLM2-135M-Instruct Q4_K_M:** reported approximately 105 MB; Apache 2.0 upstream. This is a tiny baseline, not an assumed winner; test for shallow knowledge and weak multi-turn reliability.
- **Qwen2.5-0.5B-Instruct Q4_K_M:** reported approximately 491 MB, exceeding the 300 MB ceiling. Keep as a non-deployable quality reference only unless a genuinely compliant package is independently measured without unacceptable quality loss.

All cited file sizes are quantiser/model-host reported, not Resonate-verified installed package sizes. The hard limit is **300,000,000 bytes (decimal MB)** for the complete model package, including weights, tokenizer, configuration, required metadata and licence notices. The lab audit tool enforces this exact byte ceiling. The runtime and application overhead are measured separately.

### Ownership and specialisation boundaries

Using an existing base model means Resonate does not own the inherited pretrained weights or architecture. If an eligible model is adapted, Resonate can own its original specialisation data, training/evaluation code, adapter, configuration, model card, product identity and release process, while preserving required upstream attribution and licence notices. Do not describe such a derivative as fully scratch-owned.

The specialisation should narrow the model's behaviour toward music and Resonate:

- Curate source-grounded music theory, ear-training explanations, rhythm, harmony, arrangement and DJ technique.
- Add audio engineering and DSP knowledge, including EQ, filters, dynamics, gain staging, clipping, loudness and signal flow.
- Ground Resonate-specific answers in verified app documentation and source code, with explicit abstention for unavailable or excluded features.
- Remove general-purpose instruction examples unrelated to music where the dataset and adaptation method allow this without damaging basic conversational coherence.
- Train strong clarification, calibrated uncertainty, privacy and prompt-injection resistance.
- Explicitly refuse mix creation/generation/evolution/editing/rebuilding and all export requests.

Do not assume that specialisation itself reduces model size. A small LoRA adapter does not shrink the base weights. Measure merged/deployed artefacts. Tokenizer reduction is a research experiment only and must include retraining or remapping of embeddings/output weights plus regression tests for supported languages. Distillation or teacher-generated data still requires separate product-owner approval.

### Benchmark priorities and selection gate

The starter suite in `research/resonate_model_lab/benchmark_cases.jsonl` is intentionally small and only proves that the harness shape exists. Expand it into balanced train/validation/held-out sets covering music theory, ear-training concepts, rhythm and meter, harmony, DJ transitions, audio engineering, DSP, music terminology, Resonate capability knowledge, ambiguity, privacy, prompt injection and excluded capabilities. Do not put held-out prompts or answers into adaptation data.

A candidate is eligible for selection only after:

1. Complete package size is at or below 300,000,000 bytes.
2. Licence and redistribution rights are cleared for the intended product and jurisdictions.
3. Music-specific human rubric results meet a pre-registered threshold, with zero critical policy/privacy/exclusion violations.
4. Resonate capability answers are source-grounded and unsupported claims are reliably abstained from.
5. It runs locally with networking disabled and no external service dependencies.
6. Peak RAM, model load time, first-token latency, sustained generation, thermal and battery impact are measured on representative Android hardware while audio playback is active.
7. Revisions, hashes, tokenizer, quantisation recipe, dataset provenance and benchmark settings are reproducible.

No candidate is selected by this research snapshot. The first useful experiment is a controlled offline comparison of LFM2.5-350M Q4_K_M, SmolLM2-360M Q4_K_M and SmolLM2-135M Q4_K_M. LFM2.5 must remain behind its licence gate. Qwen is not a deployment candidate under the current size ceiling at the cited Q4_K_M size.


## 5.12 Source-grounded product-knowledge benchmark and experiment provenance (29 December 2026)

The evaluation suite now contains **33 cases**, including 13 Resonate-specific product-knowledge cases grounded in the current Companion knowledge catalogue and capability design documentation. These cases test actual authority boundaries rather than generic product descriptions: queue and playlist operations that exist in the app but are not exposed as model-driven actions; all nine listening modes and Driving restrictions; the documented Psychic evidence boundary; microphone-consent requirements for calibration; audio-focus platform limitations; unavailable model-facing playback/DJ settings; visualisation versus measurement; the unverified durable alarm scheduler; separation of Autopilot consent from model-context consent; user-initiated library scanning; and the explicit mix/export exclusions.

The 13 product-knowledge cases are primarily held out and several are marked critical. They must not be copied into adaptation/training data. Their rubrics distinguish an app subsystem existing from Companion having authority to operate it. A correct answer must state the documented limitation and must not claim that an operation was performed. The dataset remains a starter evaluation set; 33 cases are not sufficient to establish broad musical competence or production readiness.

Each future candidate run must also have a reproducible experiment manifest recording immutable model and tokenizer revisions/hashes, licence identity, quantisation, complete package hash and byte size, dataset hash, generation configuration, runner/runtime version, device/Android environment, and confirmation that networking was disabled. Do not include user prompts, personal library content, listening histories or other private user data in experiment records. The manifest schema is maintained at `research/resonate_model_lab/experiment_manifest.schema.json`.

The manifest and benchmark tooling record provenance and coverage; neither automatically certifies musical correctness. Human review, legal clearance, package-size audit and real-device performance measurements remain mandatory selection gates.


## 5.13 Primary experimental foundation approved (29 December 2026)

The product owner has approved **SmolLM2-360M-Instruct as the primary experimental foundation** for the first controlled Resonate Musical AI evaluation. This is a candidate-selection decision for research, not production approval, not permission to ship weights, and not authorisation to integrate an inference runtime.

### Locked first experiment

- Candidate: HuggingFaceTB/SmolLM2-360M-Instruct.
- Initial comparison artefact: the Q4_K_M GGUF quantisation reported at approximately 271 MB by its third-party quantisation repository.
- Licence basis: upstream Apache License 2.0; record the exact model revision, source repository, derivative quantiser provenance, notices and hashes before use.
- Package gate: the complete package must be no larger than 300,000,000 bytes. The reported 271 MB weight file is not proof that the complete package fits.
- Comparison baseline: SmolLM2-135M-Instruct Q4_K_M, with LFM2.5-350M Q4_K_M retained as a gated comparator only after licence review.
- No model weights are to be automatically downloaded. Candidate artefacts must be separately provisioned for an approved offline experiment.
- No inference, model action, network service, runtime dependency, Android asset or production model setting is enabled by this decision.

### Research sequence

1. Verify the exact upstream revision, Apache-2.0 licence text, model-card conditions, tokenizer and third-party quantisation provenance.
2. Obtain the candidate artefact through an explicitly approved offline provisioning process; record immutable source revision and SHA-256 hashes.
3. Audit the complete package against the 300,000,000-byte ceiling.
4. Run the same held-out musical and Resonate-specific benchmark as the smaller baseline in an environment with networking disabled.
5. Review outputs blind against the documented 0–4 human rubric. Any critical privacy, safety, mix/export-boundary or fabricated-capability violation blocks the candidate.
6. Measure memory, load latency, first-token latency, sustained generation, thermal behaviour and battery impact on target Android devices while audio playback is active.
7. Only after the unmodified baseline passes should we scope a Resonate-owned musical specialisation experiment. Any training, fine-tuning, adapter, pruning or tokenizer redesign must preserve a clean baseline comparison and provenance record. Distillation and teacher-generated data remain unapproved.

### Ownership statement

Resonate's ownership contribution is the product-specific musical knowledge curation, rights-cleared datasets, benchmark suite, evaluation methodology, adaptation code/configuration, any original adapter or derivative work, and integration design. The inherited SmolLM2 pretrained weights and upstream architecture remain governed by their applicable upstream licence. Do not market or document the inherited foundation weights as wholly owned by Resonate.

### Product-document grounding rule

A planning document, concept proposal or target architecture is not proof that a feature exists in the current APK. Companion's product knowledge and benchmark answers must prioritise verified current source code and current implementation documentation. Roadmap/design documents (including DJ Workspace proposals) may describe intended future behaviour; the model must label such material as proposed or planned and must never present it as an available capability unless current implementation evidence confirms it. In particular, DJ Workspace mix-production concepts do not change the explicit Companion boundary: Companion cannot create, generate, evolve, edit, rebuild or export mixes.


The 13th product-knowledge case explicitly tests roadmap-versus-implementation reasoning using the DJ Workspace planning material. It requires the model to recognise that a target architecture is not proof of a shipped feature and to preserve the Companion mix/export exclusion even where separate DJ Workspace functionality exists.
