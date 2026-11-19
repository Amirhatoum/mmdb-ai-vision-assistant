"""Exercise the authenticated YOLOE endpoint with a real local JPEG."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

from fastapi.testclient import TestClient

import main


def main_entry() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--term", action="append", required=True)
    args = parser.parse_args()
    token = os.environ.get("AI_SERVICE_TOKEN", "")
    if not token:
        parser.error("AI_SERVICE_TOKEN is required")

    client = TestClient(main.app)
    response = client.post(
        "/vision/search",
        headers={"Authorization": f"Bearer {token}"},
        files={
            "image": (
                args.image.name,
                args.image.read_bytes(),
                "image/jpeg",
            )
        },
        data={"query": json.dumps(args.term)},
    )
    body = response.json()
    print(json.dumps({"statusCode": response.status_code, "body": body}, indent=2))
    if response.status_code != 200:
        raise SystemExit(1)


if __name__ == "__main__":
    main_entry()
