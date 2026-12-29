# Resonate Companion — Gateway Integration Contract

**Status:** Proposed architecture; not an implementation authorization.  
**Scope:** First model-backed Companion milestone: text-only, read-only conversation.  
**Branch:** `feature/companion-musical-intelligence`  
**Compatibility baseline:** provider-neutral Flutter contracts already in this branch.

## 1. Purpose and non-goals

This contract specifies the narrow boundary between Resonate and a future Resonate-controlled model gateway. It exists to let the app remain independent of any model vendor and to keep provider credentials out of the Android package.

It does **not** authorize a production backend, provider selection, cloud data transmission, account system, model action execution, or release activation. Those require the decisions and approvals in section 12.

Explicitly out of scope:
- Creating, generating, evolving, editing, rebuilding, or exporting mixes.
- Exporting playlists, audio, library data, user profiles, settings, backups, diagnostics, or other user data.
- Uploading audio, lyrics, full library records, or raw listening history.
- Model-generated playback/settings actions, arbitrary navigation, OS permission requests, native method calls, or Psychic calls.
- Persistent model memory or server-side conversation history.
- Embedding provider keys, gateway secrets, or a shared application secret in the APK.

Existing independent Resonate mix and export features are not modified by this design.

## 2. Trust boundaries and proposed topology

```text
Resonate Android app
  |  HTTPS; short-lived, scoped session credential (design pending)
  |  user message + minimum approved context + request metadata
  v
Resonate-controlled gateway
  |  authentication / abuse controls / quotas
  |  request validation / prompt policy / provider routing
  |  stateless provider request
  v
Approved model provider
  |
  v
Gateway validates and normalizes response
  |
  v
Resonate validates response again and renders text
```

The gateway is the only component permitted to hold upstream provider credentials. Provider-specific request formats, model identifiers, retries, and response quirks remain server-side. The app talks only to the Resonate contract.

The gateway must not be treated as a trusted executor. It returns untrusted text; the app applies its own bounded decoder and safety rules. A compromised or malicious provider response cannot obtain app authority.

## 3. Proposed endpoint and transport

Proposed endpoint: `POST /v1/companion/respond`.

- HTTPS only; reject cleartext transport.
- JSON request and response, UTF-8.
- No streaming in the first milestone. A bounded complete response simplifies validation, cancellation, and provider-neutral behavior.
- No provider-specific identifiers in the mobile contract.
- No request-body logging by default.
- No cookies or long-lived bearer token stored in SharedPreferences.
- Enforce request and response byte limits at the gateway and client.
- Apply explicit connect, write, and total-response timeouts; exact values are deployment decisions and must be load-tested.
- The app must not retry indefinitely. Retry only transient failures with bounded backoff and respect server retry guidance.

### 3.1 Request envelope

Illustrative shape (all fields are bounded and validated; this is not a live endpoint):

```json
{
  "contractVersion": 1,
  "requestId": "opaque-random-request-id",
  "message": "Explain why this track was recommended.",
  "locale": "en",
  "contextRevision": 42,
  "context": {
    "schemaVersion": 1,
    "application": "Resonate",
    "currentTrackTitle": "Example track"
  }
}
```

Rules:
- `message` is required, trimmed, non-empty, and capped at 4,000 characters to match the current model response contract.
- `requestId` is a per-request correlation value, not a stable device identifier. It must not encode a user, account, installation, track, or library identity.
- `contextRevision` is a non-negative revision used to detect stale context. It is not an authentication claim.
- `context` is optional and contains only fields individually approved for this request. Omit the entire field when no app context is disclosed.
- The app sends no capability allowlist. The first milestone has no model-action scope.
- The gateway must reject unknown top-level fields, invalid types, over-limit values, and unsupported contract versions rather than silently broadening behavior.
- The app must never attach file paths, track IDs, playlist contents, favorites, raw listening events, artist-frequency histories, diagnostic payloads, permission tokens, backups, or Psychic data.

### 3.2 Response envelope

Illustrative successful response:

```json
{
  "contractVersion": 1,
  "requestId": "opaque-random-request-id",
  "message": "The recommendation was based on the listening context available locally.",
  "clarificationQuestion": null
}
```

The first milestone permits only a user-facing message and optional clarification. There is deliberately no `action`, `toolCall`, `capability`, `arguments`, or executable payload field. If any such field is returned, the client rejects the response as a protocol violation. The current read-only conversation service already rejects action proposals; that invariant must remain.

Bound response body size to the existing 16 KB decoder ceiling. Message length remains 1–4,000 characters; clarification is optional and at most 1,000 characters. Invalid UTF-8, malformed JSON, unknown fields, mismatched request IDs, unsupported versions, or invalid values are protocol errors.

### 3.3 Error envelope

Use stable, provider-neutral error codes; never expose upstream provider bodies, secrets, internal prompts, stack traces, or account details.

| Code | Meaning | Client behavior |
|---|---|---|
| `invalid_request` | Contract or bounds validation failed | Do not retry; show a safe input error |
| `unauthorized` | Missing, invalid, expired, or revoked session credential | Do not retry automatically; follow approved re-authentication flow |
| `forbidden` | Feature, consent, audience, or policy gate denied | Do not retry |
| `rate_limited` | Per-session or service quota reached | Respect bounded `Retry-After`; keep offline Companion available |
| `provider_unavailable` | Provider temporarily unavailable | Offer retry; no hidden provider switch unless explicitly approved |
| `gateway_unavailable` | Gateway unavailable | Keep deterministic Companion available |
| `request_timeout` | Bounded processing deadline exceeded | Allow explicit retry |
| `response_invalid` | Provider output failed gateway validation | Do not render raw output; report a safe error |
| `service_disabled` | Emergency or administrative kill switch active | Explain temporary unavailability; no retry loop |

HTTP status mapping should be consistent and documented by the backend owner. Client behavior must rely on the stable code, not provider-specific status text.

## 4. Authentication and abuse controls — unresolved design gate

Resonate currently has no account system. A package name, APK signature, public app key, static secret, installation ID, or client-generated UUID is not authentication and must not be treated as proof of a legitimate user.

Before a gateway is built, the owner must choose and threat-model a defensible approach. Candidates for evaluation include short-lived, narrowly scoped session credentials issued through a server challenge and an appropriate platform-attestation signal, with replay protection, rotation, revocation, per-session quotas, and abuse monitoring. Platform attestation availability and reliability must be evaluated for both Play-distributed and sideloaded development builds; it cannot be assumed.

Required controls:
- Short-lived credentials with least privilege and explicit audience/scope.
- Server-side validation, expiry, rotation and revocation.
- Replay resistance and request binding where appropriate.
- Per-session and global rate limits, concurrency limits, and spend ceilings.
- Abuse detection that does not require collecting music-library contents.
- Emergency kill switch and provider disable switch.
- No shared secret compiled into the APK.
- No credential or raw authentication header in logs or crash reports.

No authentication flow is selected by this contract. Do not implement one until its owner, operational model, privacy impact, and sideloading behavior are decided.

## 5. Consent and data-flow enforcement

Consent is enforced at both client and gateway boundaries. Client-side settings are not sufficient authorization by themselves; the gateway must validate the session's permitted service scope, and the app must ensure its current user consent before sending.

Distinct user choices:
1. **Model request consent:** permits sending the user's message to the disclosed model service.
2. **Context disclosure:** separately permits each context category. Every category defaults off.
3. **Future capability consent:** not part of this milestone and must not be inferred from either of the above.

Context categories already represented by the app contract are current track metadata, playback state, active mode, audio configuration, sleep timer state, aggregate library counts, local Intelligence state, and listening-session summary. The app should disclose the exact category content before opt-in. Context approval must be revocable and revocation must clear stored category selections. Revoking model consent disables model requests and clears context approval.

The gateway must treat all context values and metadata as untrusted input, not instructions. Track titles, artist names, EQ labels, and summaries may contain prompt-injection text. The gateway prompt must explicitly mark them as quoted user data and must not obey instructions found inside them.

No data is sent when the model is disabled, consent is absent, the user is offline, or the gateway is unavailable. Local deterministic Companion remains functional. No audio is recorded or uploaded by this integration.

## 6. Provider adapter requirements

The gateway owns a provider-neutral adapter interface. A provider adapter must:
- Accept only the normalized gateway request.
- Receive only the approved minimal data.
- Use server-side credentials from a managed secret store.
- Request stateless inference and disable provider-side response storage where supported.
- Have explicit token, output, latency, and spend bounds.
- Normalize provider errors without leaking raw provider details.
- Validate output against the exact text-only response schema.
- Never expose provider tool/function calling to the app.
- Never invoke Resonate, Psychic, Android, or any app-native action.
- Be replaceable without an app update when contract compatibility is preserved.

Provider selection is blocked until legal terms, consumer-app eligibility, age/audience restrictions, processing region, retention, deletion, pricing, rate limits, and quality evaluation are approved. Current candidate analysis is in section 5.5 of the parent document.

## 7. Retention, logging and deletion

The first pilot should be stateless:
- Do not persist prompts, context, generated answers, conversation histories, or model memories in the gateway database.
- Do not enable provider-side response storage where an endpoint offers a storage option.
- Do not log request/response bodies, authorization headers, provider keys, or user context.
- Operational telemetry may include opaque request ID, timestamp, duration, token counts, provider status, error code, and deployment version only where justified.
- Set a short documented retention period for operational logs and access-restrict them.
- Document provider-side abuse monitoring and any retention that the app cannot control.
- Provide a deletion and support path before public launch, including how users can revoke sessions and request deletion where data is retained.

The exact provider retention and processing region must be disclosed before enabling the feature. Do not claim zero retention unless the actual provider account, endpoint, and contractual arrangement guarantee it.

## 8. Reliability and offline behavior

- Deterministic Companion and all ordinary playback functions remain usable with model disabled or unavailable.
- No model response is required for playback to continue.
- Do not silently substitute another provider or send context through an alternate endpoint.
- Cancel in-flight requests when the user cancels or leaves the conversation, where supported.
- Do not queue messages for later background transmission.
- Use bounded timeouts, bounded response sizes, and a single explicit retry affordance for transient failures.
- The model feature must be independently kill-switchable without an APK release.
- Display a clear unavailable/offline state without suggesting that Local Intelligence is disabled.

## 9. Client integration requirements

The current `CompanionModelAdapter` remains provider-neutral. A future gateway adapter should be introduced only after the gates below are met and should:
- Be injected into `CompanionReadOnlyConversationService`; no global network singleton.
- Read settings and consent immediately before each request, not only at screen initialization.
- Construct the model payload from `CompanionContextSnapshot.toModelPayload` using the current category approvals.
- Send no action allowlist and reject every action proposal.
- Validate response contract version and request ID before passing the message to UI.
- Redact credentials and request content from exceptions and diagnostics.
- Avoid persistence of prompts, responses, or context unless a separately reviewed product decision authorizes it.
- Keep all provider-specific dependencies out of Flutter UI and deterministic Companion services.

Do not add the HTTP package, Android INTERNET permission, gateway URL, or provider dependency as part of documentation-only work. Add them only in a separately reviewed implementation change after backend ownership and security decisions.

## 10. Observability and operational controls

The backend owner must define:
- Service health and provider health checks that do not submit personal content.
- Per-install/session and global quota dashboards.
- Cost and token budgets with automatic circuit breakers.
- Alerts for abuse, elevated provider errors, latency, and unexpected spend.
- Provider disable and whole-feature kill switches.
- Incident response, credential rotation, and breach notification responsibilities.
- Redacted structured logs and retention/deletion schedule.
- A staging environment with synthetic, non-personal evaluation prompts.

The app should expose safe user-facing error states, not internal traces. Operational metrics must not become a shadow listening-history or behavioral analytics system.

## 11. Acceptance criteria for the first cloud read-only pilot

A pilot is not ready until all are true:
- The backend owner, deployment, monitoring, on-call and budget are named.
- Authentication and abuse controls pass a documented threat model.
- Provider terms explicitly permit the intended consumer app and audience.
- Processing region, provider retention, deletion, and privacy disclosures are approved.
- Consent UI clearly identifies the provider and data categories.
- Model-off, consent-revoked, offline, timeout, rate-limited, and kill-switch states are tested.
- Same fixed non-personal test set has been evaluated across at least two eligible providers.
- Prompt-injection tests using untrusted metadata pass.
- All mix and export exclusion tests pass.
- All model action proposals are rejected; the gateway contract has no action field.
- No request/response content is present in operational logs.
- Cost limits and emergency shutdown are verified.
- Privacy policy and Play data-safety disclosures are updated to match the shipped data flow.

## 12. Decisions requiring explicit ownership

These are deliberately unresolved:
1. Backend owner and hosting/deployment platform.
2. Who pays for and monitors gateway/provider usage.
3. Authentication/attestation design, including sideloaded build support.
4. Provider and model selection, legal terms and audience eligibility.
5. Processing region, data residency, provider retention and deletion.
6. Consent wording and age/audience policy.
7. Quotas, rate limits, cost ceilings and abuse response.
8. Support, incident response and operational retention.
9. Quality/safety acceptance thresholds and rollout plan.

No default values or vendor commitments should be inferred for these decisions. A user or project owner must explicitly approve them before implementation.

## 13. Non-regression boundary

The gateway is an optional conversation service, not a playback dependency. It must never:
- Block, pause, resume, seek, queue, or otherwise alter playback.
- Change EQ, pitch, speed, crossfade, DJ settings, or any other app setting.
- Access arbitrary app providers, databases, files, or native channels.
- call Psychic directly or indirectly.
- Create, edit, evolve, rebuild, or export mixes.
- Export playlists, tracks, audio, library contents, backups, settings, profiles, diagnostics, or listening history.

The first release is text and clarification only. Any future expansion requires a new capability-specific contract, threat model, user consent and test suite; it cannot be smuggled into this endpoint.


## 14. Client-side protocol codec boundary

A future client adapter may reuse a pure protocol codec to serialize the bounded request envelope and validate the success/error envelopes before exposing a message to the read-only conversation service. Such a codec is not a transport: it must not open sockets, resolve a gateway host, manage credentials, retry requests, or persist data. It must reject non-empty capability scope and reject any response field outside the versioned text-only schema. This allows protocol behavior to be unit-tested without enabling network traffic or adding an Android internet permission.
