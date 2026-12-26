# Companion: musical intelligence proposal

Status: brainstorm / design only. No implementation authorized. Prioritize outstanding critical fixes and Phase 3 verification. For You is the dedicated Companion interface. This proposal is not a commitment to a particular model or vendor.

## Vision
Companion is a musical center brain, not a generic chatbot. It understands available library, current playback, user preferences and context, and can operate the same app actions a user can, subject to consent, permissions and platform limits. Offer immediate useful actions with minimal onboarding; learn incrementally from explicit feedback and permitted listening signals. Never require a long history before acting. Explain what is learned, allow correction and reset.

## Experiences
- Build and edit a sound profile from a few choices or a sample track; suggest changes based on feedback, not silent overrides.
- Like a track on request, queue favorites or tracks by well-known artists from playback history (clarify what 'famous' means if needed; history frequency is not global popularity). Explain selection and offer undo.
- Schedule a specific song or playlist as an alarm; preview the selection, timezone, recurrence, volume and fallback. Require OS alarm/notification permissions where applicable; explain reliability limits, battery restrictions, offline availability and device restart behavior. No promise to wake a powered-off device.
- Sleep timer: fade/pause playback and optionally close the app where OS permits; never promise force-closing or shutting down the device. Confirm schedule and allow cancellation.
- Navigate to a requested screen, explain controls in context, and offer guided actions. First-install overview is skippable, replayable, and accessible; do not remove essential labels, accessibility or safety instructions in favor of AI.
- Discover relationships between tracks, artists, energy and routines; suggest queues, transitions and profiles with reasons and uncertainty. Use local library availability and avoid inventing tracks.
- For You: conversational input, contextual suggestions, active mode and permission status, upcoming routines, action previews/history, undo, profile controls and privacy settings. Provide a usable non-AI experience when disabled.

## Consent and operational modes
Model off by default. Show a clear privacy policy before enabling; require affirmative acceptance and explicit enablement, separately from optional data permissions. Provide a prominent disable switch, revoke permissions, cancel pending jobs, and explain deletion/retention. No background learning or model calls while disabled. Existing user-created alarms/timers should have clearly separate ownership and explicit cancellation choices.
- Suggest: read only the data explicitly permitted; recommend actions, never execute them.
- Assist: prepare and explain actions, execute only after confirmation for each action or clearly scoped batch. Show effects and undo where possible.
- Autonomous: opt-in, bounded delegation with per-capability permissions, time windows, limits and revocation. May execute low-risk reversible actions such as queueing within a chosen scope; require confirmation for new persistent schedules, destructive edits, external sharing, purchases, permission changes or sensitive data. Never bypass OS consent or silently expand scope. Show action log and pause/stop control.
Learning does not itself grant authority. Separate capability readiness (confidence, available data, tested tools) from permission grants. Offer useful actions immediately; unlock suggestions for advanced capabilities as evidence improves, with user approval before expanding authority. Confidence can decrease; allow corrections and manual override within safety bounds.

## Architecture options
- Intent planner: interprets requests into typed, validated app commands, not arbitrary code or UI taps. Reuse existing playback, queue, sound profile, favorites, navigation and scheduling services. Inventory supported commands first; do not claim universal access before coverage exists.
- Policy gate: checks mode, scope, consent, action risk, freshness and platform permissions outside the model. Dry-run previews, confirmation tokens, idempotency, cancellation and bounded execution. Treat track metadata and imported text as untrusted data, never instructions.
- Context store: minimal local preferences and feedback with provenance, timestamps, confidence and retention; distinguish explicit likes from inferred preferences. Optional cloud processing only with disclosed data flow, provider, retention and separate permission; assess local models, deterministic fallback, cost, latency and offline behavior before choosing.
- Scheduler: OS-supported durable jobs with reboot/timezone/DST handling, deduplication, cancellation and fallback. Alarm playback must respect OS restrictions and user settings; test on actual devices.
- Guidance: screen/route registry and maintained feature descriptions, deep links, accessible highlights and deterministic fallback. No unrestricted navigation or fabricated controls.
- Audit and privacy: user-visible action history, reason, undo, export/delete profile, per-source permissions, no sensitive content in logs. Define retention, security review, threat model and model evaluation before rollout.

## Proposed delivery gates (future only)
1. Inventory app actions, data flows and consent requirements; define capability registry and UX prototype.
2. Read-only suggestions and skippable guided overview; immediate utility without history.
3. Confirmed actions for favorites, queue, profile and timers; verify error handling and undo.
4. Scoped autonomous routines with explicit permissions, revocation, device scheduling tests and safety evaluation.
5. Incremental learning and richer relationships; measure usefulness, corrections, false actions, privacy and battery impact.

## Open decisions
Local vs cloud model and offline fallback; definition of artist popularity; policy wording and data retention; OS scheduling feasibility; whether existing For You components can be reused; exact action inventory and permission matrix. No code changes or implementation until critical fixes are complete and user approves a scoped plan.
