"""Compatibility entry point for the complete MMDB Vision FastAPI app."""

import sys

# On Windows, use the operating system's trusted certificate authorities for
# optional provider HTTPS calls. Certificate verification remains enabled.
if sys.platform == "win32":
    import truststore

    truststore.inject_into_ssl()

from main import app as app
