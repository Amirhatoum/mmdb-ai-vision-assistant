"""Authentication shared by the private AI endpoints."""

import os
import secrets

from fastapi import Header, HTTPException


def require_service_token(authorization: str | None = Header(default=None)) -> None:
    """Require the backend-to-AI bearer token."""
    expected = os.getenv("AI_SERVICE_TOKEN", "")
    if len(expected) < 32:
        raise HTTPException(status_code=503, detail="AI service authentication is not configured")

    prefix = "Bearer "
    if authorization is None or not authorization.startswith(prefix):
        raise HTTPException(status_code=401, detail="Authentication required")

    supplied = authorization[len(prefix) :].strip()
    if not secrets.compare_digest(supplied, expected):
        raise HTTPException(status_code=401, detail="Invalid service token")
