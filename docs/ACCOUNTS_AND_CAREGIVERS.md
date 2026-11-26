# Accounts, caregivers, SOS and calls

Status on 2026-11-26 (fourth round): implemented and tested automatically
and against the live stack (`tools/smoke_linking.py`, 41 checks;
`tools/smoke_accounts.py`, 26 checks); **phone and two-person (caregiver +
user) tests are still pending**, see `FINAL_ACCEPTANCE_MATRIX.md`.

Migrations: `db/init/003_accounts.sql` then `db/init/004_link_permissions.sql`
(both additive and idempotent).

## Model

| Table (db/init/003_accounts.sql) | Holds |
| --- | --- |
| `accounts` | email (lower-case, unique), bcrypt password hash (cost 12), role `user` or `caregiver`, name, language, bcrypt hash of the recovery code, failed-login counter and lock |
| `account_sessions` | one row per signed-in device (`mobile` / `dashboard`), 30-day absolute expiry, revocation time |
| `caregiver_links` | user ↔ caregiver, status `invited → pending → active → revoked`, `share_location`, `allow_calls` |
| `shared_locations` | latest location of a user, kept **only** while at least one active link shares location |
| `sos_alerts` | manual or fall alerts, `open → acknowledged → resolved` / `cancelled` |

`mmdb_app` (the backend's database role) has **no** privileges on these
tables. Everything goes through `SECURITY DEFINER` functions that read the
acting account from `app.current_user_id` (set per transaction from the
verified token) and check ownership or an active link. A bug in the Go code
therefore cannot `SELECT` another person's data. `db/tests/accounts_test.sql`
proves this inside a rolled-back transaction.

The migration is additive and idempotent; on an existing database:

```powershell
Get-Content db/init/003_accounts.sql -Raw | docker exec -i mmdb-vision-database-1 psql -U mmdb -d mmdb -v ON_ERROR_STOP=1
```

## Sign-in and sessions

* `POST /api/v1/auth/signup | login | recover` (10 requests/min/IP). The
  phone sends `"client":"mobile"` and receives a bearer token. The dashboard
  receives an HttpOnly, SameSite=Strict cookie from a same-origin request and
  never sees the token.
* Tokens are the existing HS256 access tokens plus `sid` and `role`. Every
  request checks the session row (15 s cache), so logout, a password change
  and recovery end sessions immediately. Tokens last 12 h; the phone refreshes
  with `POST /api/v1/account/refresh` when less than 2 h remain.
* Five wrong passwords lock the account for 15 minutes. Unknown emails get
  the same answer and timing as wrong passwords.
* **Password recovery** uses the 16-character recovery code shown once at
  signup (and re-issuable while signed in with the password). There is no
  email/SMS service, so there is no other reset path; an unverified reset
  was deliberately not built. A used code is replaced.
* Development tokens (no `sid`) still work for the developer session. The
  app uses them only if the person taps "Developer session" in a test build;
  they are rejected by every `/api/v1/account` route.

## Linking a caregiver (both directions, user always approves)

Phone: More → **ربط مرافق / Link a caregiver** (next to SOS). Dashboard:
**Link a person**.

**A — the user gives a code.** The user presses "Generate invitation code";
the 8-character code (`XXXX-XXXX`, alphabet without 0/1/I/O) is shown large,
spoken letter by letter, and can be copied or shared with the Android share
sheet. The caregiver types it under "Link a person". The link is
**pending**: the caregiver sees nothing.

**B — the caregiver gives a code.** The caregiver presses "Create my code"
under "Link a person" → "Or give the person your code". The user types it
on the phone, or presses "Say the code" and dictates it letter by letter.
The link is **pending**.

In both cases the phone announces the request with the caregiver's name and
e-mail and opens an approval page: seven permission switches (only
emergency alerts pre-selected), **Approve** or **Reject**. Nothing is ever
approved automatically.

Codes: cryptographically random, stored only as SHA-256 hashes, valid 30
minutes, single use (consumed in the same statement that creates the link),
a new code replaces the previous one, the caregiver can cancel theirs.
Wrong codes are limited per IP (10 requests/minute on account routes) and
per account (10 wrong codes in 15 minutes → HTTP 429). Errors are the same
for unknown, used, cancelled and expired codes (no enumeration).

## Permissions (`004_link_permissions.sql`, all off by default)

| Permission | Caregiver gets |
| --- | --- |
| `sosAlerts` | SOS and fall alerts; can acknowledge/resolve them |
| `shareLocation` | last-known location rounded to about 1 km and 15 minutes (phone sends every 10 min) |
| `liveLocation` | precise location, phone sends every 30 s while the app is open |
| `allowCalls` | may request a voice call (the user still accepts each call) |
| `showActivity` | phone online / assistant active / last seen |
| `shareMemories` | saved observations (text, time, objects; location only with a location permission) |
| `sharePhotos` | face-redacted thumbnails of saved photos (requires `shareMemories`) |

The checks run in the database for every request (`mmdb_link_allows`), so
turning a permission off or removing the link is immediate in the backend
and the dashboard. Account identity (name, e-mail) is visible to the other
side once a code was redeemed.

## API (all under `/api/v1/account`, account token or dashboard cookie)

| Method and path | Who | Purpose |
| --- | --- | --- |
| `POST links/invite` | user | create the user's code |
| `POST links/accept` `{code}` | caregiver | redeem a user's code → pending |
| `GET/POST/DELETE links/caregiver-code` | caregiver | status / create / cancel the caregiver's code |
| `POST links/redeem` `{code}` | user | redeem a caregiver's code → pending |
| `GET links` | both | links with names, e-mails, status, `initiatedBy`, permissions |
| `PUT links/{id}/permissions` (or `POST links/{id}/approve`) | user | approve and/or set the seven permissions |
| `POST links/{id}/reject` | user | decline a pending request |
| `DELETE links/{id}` | either | unlink (ends calls, deletes unshared location) |
| `GET caregiver/users` | caregiver | linked people with only the permitted fields |
| `GET caregiver/users/{userId}/memories` | caregiver | shared memories (`memories` permission) |
| `GET caregiver/users/{userId}/memories/{id}/media` | caregiver | redacted thumbnail (`photos` permission) |
| `POST sos`, `POST sos/{id}/acknowledge|resolve|cancel`, `GET sos` | see SOS | |
| `POST calls`, `GET calls/{id}`, `POST calls/{id}/answer|sdp|end` | see calls | |

## What a caregiver sees (`GET /api/v1/account/caregiver/users`)

Per active link: name and e-mail, the permissions, and only the permitted
details (activity, location with age and accuracy, open SOS alerts,
memories on request). Without `showActivity` the dashboard says "Activity
not shared"; without a location permission it says the person has not
shared their location. The dashboard draws OpenStreetMap tiles (the browser
fetches them from `tile.openstreetmap.org`, which learns the approximate
area being viewed). Caregivers never get conversations or the camera.

## SOS

Phone: SOS button / "طوارئ" → spoken 5 s countdown with Cancel → backend
alert with precise location (if available) and, if a phone number is set,
the SMS composer. The phone says how many caregivers were notified and later
announces "<name> saw the alert". Red Cross 140 opens the dialer only. The
app never places calls or sends SMS itself.

## Voice calls

Audio only, LAN (no TURN server): the caregiver's browser makes a WebRTC
offer; the backend relays it only after the user presses **Accept** on the
phone (the phone hears a chime and the caregiver's name). The assistant
releases the microphone for the call and restarts afterwards. Either side
ends the call; it also ends when the link is revoked, after 60 s of ringing,
or after 2 h. Offers containing video are rejected.

## Experimental fall check

Off by default. When switched on, the phone's accelerometer is watched while
the app is open. Free fall, impact and stillness, in that order, trigger a
spoken "are you okay?" with 30 s to answer. "I need help" or no answer
raises an SOS of kind `fall` to linked caregivers. Nothing calls emergency
services automatically. It has only been tested on synthetic traces.

Test builds have **Developer test: simulate a fall** under the switch. It
plays the same prompt and countdown, then only says what would have
happened (how many caregivers would be alerted, whether a location would
be included, that the dialer would open). It sends nothing to the server,
alerts nobody and never opens the dialer (`fallFollowUp` policy, unit
tested).
