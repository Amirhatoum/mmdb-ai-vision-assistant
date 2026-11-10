"""Generate a short-lived HS256 token for local MMDB Vision development."""

import argparse
import base64
import hashlib
import hmac
import json
import os
import time
import uuid


def encode(value: dict) -> str:
    data = json.dumps(value, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--user-id", default=str(uuid.uuid4()))
    parser.add_argument("--lifetime-seconds", type=int, default=3600)
    args = parser.parse_args()

    secret = os.environ.get("MMDB_JWT_SECRET", "")
    if len(secret) < 32:
        raise SystemExit("MMDB_JWT_SECRET must contain at least 32 characters")
    uuid.UUID(args.user_id)
    if not 60 <= args.lifetime_seconds <= 86400:
        raise SystemExit("lifetime must be between 60 and 86400 seconds")

    now = int(time.time())
    header = encode({"alg": "HS256", "typ": "JWT"})
    payload = encode({
        "sub": args.user_id,
        "iss": os.environ.get("MMDB_JWT_ISSUER", "mmdb-vision"),
        "aud": os.environ.get("MMDB_JWT_AUDIENCE", "mmdb-mobile"),
        "iat": now,
        "nbf": now,
        "exp": now + args.lifetime_seconds,
    })
    signing_input = f"{header}.{payload}"
    signature = hmac.new(
        secret.encode(),
        signing_input.encode(),
        hashlib.sha256,
    ).digest()
    encoded_signature = base64.urlsafe_b64encode(signature).rstrip(b"=").decode()
    print(f"{signing_input}.{encoded_signature}")


if __name__ == "__main__":
    main()
