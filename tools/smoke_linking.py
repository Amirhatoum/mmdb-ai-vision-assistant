"""Live end-to-end check of caregiver linking in both directions.

Covers the linking acceptance list against a running stack (API level, the
same calls the phone and the dashboard make): user code -> caregiver ->
approve -> location -> revoke location -> unlink; caregiver code -> user ->
approve; reject; expired, reused and wrong codes; cross-account access.
Creates throwaway @example.test accounts and prints the SQL that removes
exactly those accounts afterwards.

    python tools/smoke_linking.py --base http://127.0.0.1:8080
"""
import argparse
import secrets
import sys

from smoke_accounts import call


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default="http://127.0.0.1:8080")
    base = parser.parse_args().base.rstrip("/")
    run = secrets.token_hex(4)
    failures = []
    emails = []

    def check(name, condition, detail=""):
        print(("PASS " if condition else "FAIL ") + name + ("" if condition else f"  {detail}"))
        if not condition:
            failures.append(name)

    def signup(kind, role, name):
        email = f"link-{kind}-{run}@example.test"
        emails.append(email)
        status, body = call(base, "POST", "/auth/signup", body={
            "email": email, "password": "link-pass-" + run, "role": role,
            "displayName": name, "language": "ar", "client": "mobile"})
        check(f"1/2 create {kind} account", status == 201, (status, body))
        return body.get("accessToken"), body.get("userId")

    user, user_id = signup("user", "user", "Rana Test")
    carer, _ = signup("carer", "caregiver", "Maya Test")
    other_user, _ = signup("other-user", "user", "Sami Test")
    stranger, _ = signup("stranger", "caregiver", "Stranger Test")

    def overview(token):
        _, body = call(base, "GET", "/account/caregiver/users", token)
        return body.get("users") or []

    # ---- Flow A: the user's code
    status, body = call(base, "POST", "/account/links/invite", user)
    check("3 user generates code", status == 201 and len(body.get("code", "")) == 9, body)
    code = body.get("code", "")
    status, body = call(base, "POST", "/account/links/accept", carer, {"code": code})
    check("4 caregiver enters code on dashboard", status == 200 and body.get("status") == "pending", body)
    link = body.get("linkId")
    check("4 nothing visible before approval", overview(carer) == [])
    _, body = call(base, "GET", "/account/links", user)
    pending = [l for l in body.get("links", []) if l.get("id") == link]
    check("5 user sees the caregiver's identity before approving",
          pending and pending[0].get("caregiverEmail") == emails[1] and pending[0].get("status") == "pending", body)
    status, _ = call(base, "PUT", f"/account/links/{link}/permissions", user, {"sosAlerts": True})
    check("5 user approves (alerts only)", status == 200)
    entry = (overview(carer) or [{}])[0]
    check("5 minimum by default: no activity, location, calls",
          "online" not in entry and "location" not in entry and entry.get("allowCalls") is False, entry)

    status, _ = call(base, "PUT", f"/account/links/{link}/permissions", user,
                     {"sosAlerts": True, "liveLocation": True, "showActivity": True})
    check("6 user grants live location and activity", status == 200)
    call(base, "POST", "/account/presence", user, {"assistantActive": True})
    status, body = call(base, "POST", "/account/location", user, {"latitude": 33.89381, "longitude": 35.50182, "accuracyM": 8})
    check("6 phone location stored", body.get("sharing") is True, body)
    entry = (overview(carer) or [{}])[0]
    location = entry.get("location") or {}
    check("7 dashboard shows identity, online, precise location and time",
          entry.get("email") == emails[0] and entry.get("online") is True
          and abs(location.get("latitude", 0) - 33.89381) < 1e-6 and location.get("recordedAt"), entry)

    status, _ = call(base, "PUT", f"/account/links/{link}/permissions", user, {"sosAlerts": True, "shareLocation": True})
    entry = (overview(carer) or [{}])[0]
    location = entry.get("location") or {}
    check("7 last-known permission gives only an approximate location",
          location.get("latitude") == 33.89 and (location.get("accuracyM") or 0) >= 1000, entry)

    status, _ = call(base, "PUT", f"/account/links/{link}/permissions", user, {"sosAlerts": True})
    check("8 user revokes location", status == 200)
    entry = (overview(carer) or [{}])[0]
    check("9 location disappears immediately", "location" not in entry and "online" not in entry, entry)

    status, body = call(base, "POST", "/account/sos", user, {"kind": "manual"})
    check("SOS reaches the linked caregiver", status == 201 and body.get("caregiversNotified") == 1, body)
    alert = body.get("id")
    status, _ = call(base, "POST", f"/account/sos/{alert}/acknowledge", carer)
    check("caregiver acknowledges SOS", status == 200)
    call(base, "POST", f"/account/sos/{alert}/resolve", user)

    status, _ = call(base, "DELETE", f"/account/links/{link}", user)
    check("10 unlink", status == 200)
    _, body = call(base, "GET", "/account/sos", carer)
    check("10 all access revoked (people, alerts)", overview(carer) == [] and body.get("alerts") == [], body)

    # ---- Flow B: the caregiver's code
    status, body = call(base, "POST", "/account/links/caregiver-code", carer)
    check("11 caregiver generates code", status == 201, body)
    carer_code = body.get("code", "")
    status, _ = call(base, "POST", "/account/links/redeem", carer, {"code": carer_code})
    check("11 a caregiver cannot redeem a caregiver code", status == 403)
    status, body = call(base, "POST", "/account/links/redeem", user, {"code": carer_code.lower()})
    check("11 user enters caregiver code on phone", status == 200 and body.get("status") == "pending", body)
    link_b = body.get("linkId")
    check("11 still nothing visible until the user approves", overview(carer) == [])
    status, _ = call(base, "POST", f"/account/links/{link_b}/approve", carer, {"sosAlerts": True})
    check("11 caregiver cannot approve for the user", status == 403)
    status, _ = call(base, "PUT", f"/account/links/{link_b}/permissions", user, {"sosAlerts": True, "allowCalls": True})
    check("11 user approves and chooses permissions", status == 200)
    entry = (overview(carer) or [{}])[0]
    check("11 caregiver appears linked with calls allowed", entry.get("userId") == user_id and entry.get("allowCalls") is True, entry)

    # ---- Reject
    status, body = call(base, "POST", "/account/links/caregiver-code", stranger)
    status, body = call(base, "POST", "/account/links/redeem", other_user, {"code": body.get("code")})
    reject_link = body.get("linkId")
    status, _ = call(base, "POST", f"/account/links/{reject_link}/reject", other_user)
    check("12 user rejects a request", status == 200)
    check("12 rejected caregiver sees nothing", overview(stranger) == [])

    # ---- Codes
    status, body = call(base, "POST", "/account/links/redeem", user, {"code": carer_code})
    check("13 reused code refused with 'already used'", status == 409 and body.get("reason") == "used", (status, body))
    status, body = call(base, "POST", "/account/links/caregiver-code", stranger)
    own = body.get("code")
    status, body = call(base, "POST", "/account/links/accept", stranger, {"code": own})
    check("13 own code on the dashboard explains itself", status == 409 and body.get("reason") == "own_code", (status, body))
    status, _ = call(base, "POST", "/account/links/redeem", other_user, {"code": "ZZZZ-9999"})
    check("13 wrong code refused", status == 404)
    status, _ = call(base, "POST", "/account/links/redeem", other_user, {"code": "ZZ"})
    check("13 malformed code refused", status == 400)
    status, body = call(base, "POST", "/account/links/caregiver-code", stranger)
    cancelled = body.get("code")
    call(base, "DELETE", "/account/links/caregiver-code", stranger)
    status, _ = call(base, "POST", "/account/links/redeem", other_user, {"code": cancelled})
    check("13 cancelled code refused", status == 404)
    print("     (expired codes: covered by db/tests/link_permissions_test.sql; codes live 30 min)")

    # ---- Live camera: permission + the person's yes on the phone
    cam = f"/account/caregiver/users/{user_id}/camera"
    status, _ = call(base, "POST", cam, carer)
    check("camera request refused without permission", status == 403, status)
    call(base, "PUT", f"/account/links/{link_b}/permissions", user, {"sosAlerts": True, "allowCalls": True, "shareCamera": True})
    status, body = call(base, "POST", cam, carer)
    check("camera request pending", body.get("state") == "requested", body)
    status, _ = call(base, "GET", cam + "/frame", carer)
    check("no frame before the person accepts", status == 403, status)
    _, body = call(base, "POST", "/account/presence", user, {"assistantActive": False})
    request = body.get("cameraRequest") or {}
    check("phone heartbeat carries the request with the caregiver's name", request.get("caregiverName") == "Maya Test", body)
    carer_id = request.get("caregiverId", "")
    status, body = call(base, "POST", f"/account/camera/{carer_id}/accept", user)
    check("person accepts", body.get("state") == "sharing", body)
    status, _ = call(base, "GET", cam + "/frame", carer)
    check("camera off (no vision session) -> 404, never a stale image", status == 404, status)
    call(base, "PUT", f"/account/links/{link_b}/permissions", user, {"sosAlerts": True, "allowCalls": True})
    status, _ = call(base, "GET", cam + "/frame", carer)
    check("revoking camera permission stops frames at once", status == 403, status)

    # ---- Cross-account
    status, body = call(base, "GET", f"/account/caregiver/users/{user_id}/memories", stranger)
    check("14 unlinked caregiver cannot read memories", status == 403, (status, body))
    status, body = call(base, "GET", f"/account/caregiver/users/{user_id}/memories", carer)
    check("14 linked caregiver without memories permission cannot either", status == 403, (status, body))
    status, _ = call(base, "PUT", f"/account/links/{link_b}/permissions", other_user, {"sosAlerts": True, "liveLocation": True})
    check("14 another user cannot change this link", status == 404)
    status, _ = call(base, "DELETE", f"/account/links/{link_b}", stranger)
    check("14 a stranger cannot remove this link", status == 404)
    check("14 stranger sees nobody", overview(stranger) == [])

    # Guessing limit (per account, on top of the per-IP request limit).
    blocked = False
    for attempt in range(12):
        status, _ = call(base, "POST", "/account/links/redeem", other_user, {"code": "QQQQ-" + "ABCDEFGHJKLMN"[attempt] * 4})
        if status == 429:
            blocked = True
            break
    check("13 repeated wrong codes are blocked", blocked)

    call(base, "DELETE", f"/account/links/{link_b}", user)
    quoted = ", ".join(f"'{e}'" for e in emails)
    print(f"\nCLEANUP: DELETE FROM accounts WHERE email IN ({quoted});")
    print(f"\n{len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
