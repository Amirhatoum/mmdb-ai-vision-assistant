"""Tests for private AI endpoint authentication."""

import os
import unittest
from unittest.mock import patch

from fastapi import HTTPException

from security import require_service_token


class ServiceAuthenticationTests(unittest.TestCase):
    def test_valid_token_is_accepted(self):
        token = "a" * 32
        with patch.dict(os.environ, {"AI_SERVICE_TOKEN": token}):
            require_service_token(f"Bearer {token}")

    def test_invalid_token_is_rejected(self):
        with patch.dict(os.environ, {"AI_SERVICE_TOKEN": "a" * 32}):
            with self.assertRaises(HTTPException) as context:
                require_service_token("Bearer incorrect")

        self.assertEqual(context.exception.status_code, 401)

    def test_missing_configuration_fails_closed(self):
        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(HTTPException) as context:
                require_service_token("Bearer anything")

        self.assertEqual(context.exception.status_code, 503)
