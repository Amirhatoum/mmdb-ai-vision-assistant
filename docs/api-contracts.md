# MMDB Vision API contracts

This document describes the implemented version 1 application protocol. It is
an integration contract, not a promise that every optional provider is enabled.
All timestamps are RFC 3339 strings in UTC.

## Mobile-to-backend signaling

Before requesting camera access, Flutter calls authenticated
`GET /api/v1/mobile/preflight`. A compatible backend returns bounded,
non-cacheable JSON with `status: "ready"`, `service: "mmdb-backend"`, and
`signalingProtocol`/`dataChannelProtocol` both set to `1`. The endpoint uses the
same bearer authentication, secure-transport policy and IP rate limiting as
other protected mobile APIs. Missing, rejected, oversized or incompatible
responses stop startup before a peer connection or camera stream is created.

Flutter creates an authenticated WebRTC offer with `POST /webrtc/offer`. The request
uses `Authorization: Bearer <JWT>` and the backend binds the resulting session
to the JWT subject. Android development credentials are delivered through the
debug-only native bridge; they are not Dart defines or part of the APK.
Application backup and device-to-device restore are disabled on Android. The
release manifest rejects cleartext traffic; only the debug variant permits
HTTP for the local ADB-reversed development route.

The WebRTC data channel label is `detections`. Messages are UTF-8 JSON, use
`"version": 1`, and are capped at 8 KiB inbound and 12 KiB outbound. Unknown
types or protocol versions are ignored.

## Flutter-to-Go commands

| Type | Required fields | Purpose |
| --- | --- | --- |
| `vision.read_text` | `requestId` | Run OCR against the next live frame. |
| `assistant.ask` | `requestId`, `question`, `language`, `allowCloud`, `context` | Ask one grounded question about a fresh live frame. Context is limited to four prior turns. |
| `memory.configure` | `requestId`, `memoryEnabled`, `semanticConsent`, `mediaConsent`, `locationConsent` | Enable metadata capture and independently consent to semantic text processing, protected image storage, and one-shot location tagging for this session. |
| `memory.search` | `requestId`, `query`, `language`, `semanticConsent` | Search only the authenticated user's retained observations. |
| `memory.remember` | `requestId`, `locationRequested`, optional `location` | Save one grounded observation from fresh session evidence. `location` contains latitude, longitude, optional accuracy and acquisition time from a fresh one-shot permission-gated device request. Missing location after an opted-in attempt is stored as unavailable, never fabricated. |
| `memory.delete` | `requestId`, `memoryId` | Delete one selected, owner-scoped memory after client-side confirmation. |
| `memory.location.delete` | `requestId`, `memoryId` | Delete only the selected memory's owner-scoped location metadata. |
| `memory.clear` | `requestId` | Delete all retained observations for the authenticated user. |

Request IDs contain at most 64 ASCII letters, numbers, hyphens, or underscores.
Only one OCR, assistant, or user memory operation of each kind may be pending in
a session. `allowCloud` and `semanticConsent` are ignored unless the matching
server feature flag and credential are also present.

## Go-to-Flutter events

| Type | Important fields | Meaning |
| --- | --- | --- |
| `vision.ready` | `message` | The data channel is open. |
| `vision.detections` | `capturedAt`, `processedAt`, `objects` | Local perception observations. Boxes are normalized to the frame. |
| `vision.scene_observation` | `capturedAt`, `doorState`, `pathState`, `dogContext`, evidence fields | Bounded structured scene evidence; uncertain states remain explicit. |
| `vision.ocr_result` | `requestId`, `text`, `enhanced` | OCR result for the requested live frame. |
| `vision.ocr_error` | `requestId`, `message` | OCR was rejected or unavailable. |
| `assistant.answer` | `requestId`, `answer`, `source`, `capturedAt`, `usedCloud`, `notice` | One grounded answer. `source` identifies local or provider evidence. |
| `assistant.error` | `requestId`, `message` | The question was invalid, busy, or lacked a frame fresh enough to answer. |
| `memory.configured` | `requestId`, `enabled`, `semanticConsent`, `semanticServerEnabled`, `semanticProvider`, `mediaConsent`, `mediaServerEnabled`, `locationConsent`, `storage` | Correlated acknowledgment of the effective preferences, local/cloud semantic provider, media capability, location consent, and storage mode. |
| `memory.observation_saved` | `createdAt`, `summary`, `source`, `storage` | Confirms that metadata for a meaningful observation was durably saved. It contains no image. |
| `memory.remember_result` | `requestId`, `saved`, `mediaProtected`, `locationStatus`, optional coordinates/acquisition time, observation fields | Correlated result for an explicit current-view save, including duplicate suppression, protected-media status, and truthful location availability. |
| `memory.search_result` | `requestId`, `mode`, `answer`, `items` | Historical results. `mode` is `text` unless compatible real vectors were used. Items expose owner-authorized location only when its status is `available`. |
| `memory.delete_result` | `requestId`, `memoryId`, `deleted` | Result of deleting one owner-scoped memory and its associated protected image. |
| `memory.location.delete_result` | `requestId`, `memoryId`, `deleted` | Result of deleting only the owner-scoped saved location. |
| `memory.clear_result` | `requestId`, `deleted` | Number of this user's observations deleted. |
| `memory.error` | `requestId`, `message` | Memory request failed or was rejected. |

The app treats memory answers as historical observations and does not imply an
object is still present. Memory records contain summaries, labels, optional OCR
text, timestamps, hashes, optional embeddings, optional verified location and
an optional reference to a separately privacy-processed image. Data-channel
events never carry protected image bytes. Location acquisition must be no more
than 30 seconds old, is never polled in the background, and is available only
through authenticated owner-scoped paths.

## Authenticated visual memory gallery

Flutter and React use the same JWT-protected REST records; gallery access is not
coupled to an active WebRTC session.

| Method and path | Purpose |
| --- | --- |
| `GET /api/v1/memories?limit=&offset=&q=` | List recent owner records or run the configured semantic/text search. Results include capture/expiry time, descriptions, labels, optional OCR, privacy version, protected-media availability, and verified location metadata. |
| `GET /api/v1/memories/{id}/media` | Return the owner-authorized full privacy-processed JPEG with private no-store caching. |
| `GET /api/v1/memories/{id}/media?variant=thumbnail` | Return a bounded, server-generated JPEG thumbnail derived only from the already protected image. |
| `DELETE /api/v1/memories/{id}/media` | Delete only the protected image and its privacy metadata while retaining the observation. |
| `DELETE /api/v1/memories/{id}/location` | Delete only saved coordinates while retaining the observation and image. |
| `DELETE /api/v1/memories/{id}` | Delete the complete memory and associated private data. |

Every path uses the JWT subject and store/RLS owner boundary. Missing and
foreign records both return not-found behavior. Protected bytes are capped at
5 MiB, must remain valid JPEG, are never placed on the WebRTC data channel, and
are not exposed by an unauthenticated route.

Each detection object includes `name`, `confidence`, `source`, `kind`,
`spatialPosition`, `relativeProximity`, `visualPriority` and a normalized
`box`. Supported `kind` values are `object`, `hazard` and `traffic-sign`.
Proximity is only `near`, `mid`, `far` or `unknown`; it is relative within a
frame and must never be announced as meters. `visualPriority` is a box-geometry
attention heuristic, not a calibrated distance or safety conclusion.
Receiving `kind: hazard` does not by itself authorize proactive speech. The
mobile warning policy separately allowlists only locally validated specialist
classes; currently that set contains `pothole`. Unsupported labels remain
visible as diagnostic observations but are not spoken as hazards.

`groundSegmentation` contains bounded model-labeled surface coverage only; it
never states that a path is safe. Each region carries `confidenceAvailable`.
Semantic argmax maps set it to `false` and set the numeric placeholder to zero
instead of inventing a calibrated confidence.

## Private Python AI service

All inference routes require `Authorization: Bearer <AI_SERVICE_TOKEN>`. They
are intended for the Go backend, not direct mobile access.

| Route | Input and bounds | Output |
| --- | --- | --- |
| `GET /health` | No body | Component readiness for perception modules, OCR, questions, and embeddings. |
| `GET /metrics/perception` | No body; service bearer token required | Aggregate in-process timing and failure counters; no images or user data. |
| `POST /detect` | JPEG upload, maximum 5 MiB | Up to 100 validated local observations plus profile, components, timing and `relative-only` distance unit. |
| `POST /vision/ocr` | Raw JPEG, PNG, or WebP body, maximum 6 MiB | Bounded recognized text and preprocessing metadata. |
| `POST /vision/scene` | Raw JPEG body, maximum 5 MiB | Structured scene observation when the optional scene provider is enabled. |
| `POST /vision/question` | JPEG up to 5 MiB plus JSON `metadata` up to 8 KiB | One bounded provider answer for one transient frame. |
| `POST /vision/search` | JPEG up to 5 MiB plus JSON-array `query` form field, one to four English categories | Up to 20 YOLOE-26 text-prompt matches for an explicit on-demand search. A miss is never a safety clearance. |
| `POST /embeddings/text` | JSON up to 8 KiB with `text` and `purpose` (`document` or `query`) | Normalized 768-dimensional multilingual vector and model name. |

Question and embedding endpoints remain unavailable until their explicit
feature flags are enabled. The default embedding provider is the pinned,
local-only multilingual E5 Small checkpoint; it requires no provider
credential and performs no runtime download. Gemini embeddings require an
explicit provider selection plus a credential. Failure falls back to local
evidence or text memory search in the Go layer; it never silently labels
fallback output as provider-backed or semantic.

## Authenticated dashboard telemetry

Dashboard REST routes accept the same signed bearer JWT as mobile. They also
accept the `mmdb_dashboard_session` HttpOnly cookie. The cookie is issued only
when development mode is explicitly enabled, the configured user is a UUID,
and the request is same-origin on `localhost` or a loopback IP. Mutations also
require exact same-origin proof. Logout clears the cookie. Production leaves
the development route disabled and uses a trusted identity issuer.

`GET /api/v1/system` includes validated AI perception counters: total requests
and failures, all-time average/last/maximum processing milliseconds, plus a
nearest-rank p95 over at most the latest 128 durations. The backend fetches the
private AI metrics route with its service token. These counters contain no
frames, detections, questions, locations or user identifiers.
The console reads only an allowlisted subset of `ai.components` for module
readiness. Unknown keys, free-form errors and overlong status strings are not
rendered.

`GET /api/v1/live/sessions` is owner-scoped and adds `aiProcessingMs` and
`pipelineLatencyMs` for the latest detection. `frameCapturedAt`, `detectionAt`
and `detectionProcessedAt` are omitted until real timestamps exist; zero/year-1
placeholders are forbidden. The dashboard derives fresh/stale/clock-skew state
locally and never turns freshness into a route-safety conclusion.
Each session also reports its effective observation-memory, semantic-memory,
protected-media and location-memory consent booleans. These are diagnostic
only: the dashboard cannot grant mobile consent. `DELETE /api/v1/memories`
requires `confirm=true` and removes all owner-scoped memory records and their
associated protected media; conversation deletion has the same explicit
confirmation contract.

## Retention and isolation

Local development memory uses a stable per-development-user UUID and a private
file below the user's local application-data directory. Database mode sets the
authenticated user ID transaction-locally and relies on PostgreSQL row-level
security. Both stores apply owner filtering, duplicate suppression, expiry, and
per-user clearing. The default retention period is 30 days.
