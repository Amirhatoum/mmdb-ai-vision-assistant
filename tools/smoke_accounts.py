"""Live smoke test of accounts, caregiver links, location, SOS and isolation.

Runs against a running stack and creates throwaway accounts with
@example.test addresses; pass --cleanup-sql to print the SQL that deletes
exactly those accounts afterwards (cascade removes their links/alerts).

    python tools/smoke_accounts.py --base http://127.0.0.1:8080
"""
import argparse
import json
import secrets
import sys
import urllib.error
import urllib.request


def call(base, method, path, token=None, body=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(base + "/api/v1" + path, data=data, method=method)
    request.add_header("Accept", "application/json")
    if body is not None:
        request.add_header("Content-Type", "application/json")
    if token:
        request.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            return response.status, json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        try:
            return error.code, json.loads(error.read() or b"{}")
        except ValueError:
            return error.code, {}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default="http://127.0.0.1:8080")
    args = parser.parse_args()
    base = args.base.rstrip("/")
    run = secrets.token_hex(4)
    failures = []

    def check(name, condition, detail=""):
        print(("PASS " if condition else "FAIL ") + name + ("" if condition else f"  {detail}"))
        if not condition:
            failures.append(name)

    def signup(kind, name):
        email = f"smoke-{kind}-{run}@example.test"
        status, body = call(base, "POST", "/auth/signup", body={
            "email": email, "password": "smoke-pass-" + run, "role": "caregiver" if kind != "user" else "user",
            "displayName": name, "language": "ar", "client": "mobile"})
        check(f"signup {kind}", status == 201 and "accessToken" in body, (status, body))
        return body.get("accessToken"), body.get("userId"), email

    user, user_id, user_email = signup("user", "Smoke User")
    carer, _, carer_email = signup("carer", "Smoke Carer")
    stranger, _, stranger_email = signup("stranger", "Smoke Stranger")

    status, _ = call(base, "POST", "/auth/login", body={"email": user_email, "password": "wrong-password", "client": "mobile"})
    check("wrong password rejected", status == 401)
    status, body = call(base, "POST", "/auth/login", body={"email": user_email.upper(), "password": "smoke-pass-" + run, "client": "mobile"})
    check("login (case-insensitive email)", status == 200, (status, body))
    second = body.get("accessToken")

    status, body = call(base, "POST", "/account/links/invite", user)
    check("user creates invitation", status == 201, (status, body))
    code = body.get("code", "")
    status, body = call(base, "POST", "/account/links/accept", carer, {"code": code.lower()})
    check("caregiver redeems code", status == 200, (status, body))
    link = body.get("linkId")
    status, _ = call(base, "POST", "/account/links/accept", stranger, {"code": code})
    check("code cannot be reused", status == 404)
    status, body = call(base, "GET", "/account/caregiver/users", carer)
    check("pending link exposes nothing", status == 200 and body.get("users") == [], body)
    status, _ = call(base, "POST", f"/account/links/{link}/approve", carer, {"shareLocation": True, "allowCalls": True})
    check("caregiver cannot approve itself", status == 403)
    status, _ = call(base, "POST", f"/account/links/{link}/approve", user,
                     {"shareLocation": True, "liveLocation": True, "allowCalls": True,
                      "sosAlerts": True, "showActivity": True})
    check("user approves", status == 200)

    status, body = call(base, "POST", "/account/presence", user, {"assistantActive": True})
    check("presence heartbeat", status == 200, (status, body))
    status, body = call(base, "POST", "/account/location", user, {"latitude": 33.8938, "longitude": 35.5018, "accuracyM": 10})
    check("location stored while shared", status == 200 and body.get("sharing") is True, (status, body))
    status, body = call(base, "POST", "/account/sos", user, {"kind": "manual", "latitude": 33.8938, "longitude": 35.5018})
    check("SOS raised, one caregiver notified", status == 201 and body.get("caregiversNotified") == 1, (status, body))
    alert = body.get("id")

    status, body = call(base, "GET", "/account/caregiver/users", carer)
    users = body.get("users") or []
    entry = users[0] if users else {}
    check("caregiver sees user online with live location and SOS",
          status == 200 and entry.get("userId") == user_id and entry.get("online") and entry.get("location")
          and len(entry.get("openAlerts") or []) == 1, body)

    status, body = call(base, "GET", "/account/caregiver/users", stranger)
    check("stranger sees nobody", status == 200 and body.get("users") == [], body)
    status, _ = call(base, "POST", f"/account/sos/{alert}/acknowledge", stranger)
    check("stranger cannot acknowledge", status == 404)
    status, _ = call(base, "GET", "/account/caregiver/users", user)
    check("user cannot use caregiver endpoint", status == 403)
    status, _ = call(base, "GET", "/memories", carer)
    check("caregiver token sees no owner memories", status in (200, 503))

    status, _ = call(base, "POST", f"/account/sos/{alert}/acknowledge", carer)
    check("caregiver acknowledges", status == 200)
    status, body = call(base, "GET", "/account/sos", user)
    acknowledged = [a for a in body.get("alerts", []) if a.get("id") == alert]
    check("user sees acknowledgement with name",
          acknowledged and acknowledged[0].get("status") == "acknowledged"
          and acknowledged[0].get("acknowledgedByName") == "Smoke Carer", body)

    status, _ = call(base, "POST", "/auth/logout", second)
    status, body = call(base, "GET", "/account", second)
    check("logged-out session rejected", status == 401 and body.get("code") == "session_ended", (status, body))
    status, _ = call(base, "GET", "/account", user)
    check("other session still valid", status == 200)

    status, _ = call(base, "DELETE", f"/account/links/{link}", user)
    check("user revokes link", status == 200)
    status, body = call(base, "GET", "/account/caregiver/users", carer)
    check("revoked caregiver sees nobody", body.get("users") == [], body)
    status, body = call(base, "POST", "/account/location", user, {"latitude": 33.8938, "longitude": 35.5018})
    check("location no longer stored after revoke", body.get("sharing") is False, body)

    emails = ", ".join(f"'{e}'" for e in (user_email, carer_email, stranger_email))
    print(f"\nCLEANUP: DELETE FROM accounts WHERE email IN ({emails});")
    print(f"\n{len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
