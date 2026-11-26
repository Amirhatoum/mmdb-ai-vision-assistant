# Accounts, caregivers, SOS and calls

Status on 2026-11-26: implemented and tested automatically and against the
live stack; **phone and two-person (caregiver + user) tests are still
pending**, see `FINAL_ACCEPTANCE_MATRIX.md`.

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

## Linking a caregiver (double consent)

1. The user creates an 8-character code (phone: Settings → Account and
   caregivers; the code is spoken letter by letter). It expires in 30 min
   and works once.
2. The caregiver enters it in the dashboard ("Link a person"). The link is
   **pending**: the caregiver still sees nothing.
3. The user approves on the phone and chooses separately whether the
   caregiver may see location and may call. Either side can remove the link
   at any time; removal deletes the stored location if nobody else shares it
   and ends any call.

## What a caregiver sees (`GET /api/v1/account/caregiver/users`)

Per active link: name, phone online (heartbeat within 75 s), assistant
active, last seen, location with age (live ≤ 2 min, recent ≤ 30 min, stale
after) when permitted, open SOS alerts. The dashboard draws OpenStreetMap
tiles (the browser fetches them from `tile.openstreetmap.org`, which learns
the approximate area being viewed). Caregivers do not get the user's
memories, conversations or camera.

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
