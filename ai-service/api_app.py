
"""MMDB Vision: YOLO and OCR FastAPI application."""

import sys

# On Windows, use the operating system's trusted
# certificate authorities for HTTPS downloads.
# SSL certificate verification remains enabled.
if sys.platform == "win32":
    import truststore

    truststore.inject_into_ssl()

# Preserve the existing YOLO application.
from main import app

# Register the English/Arabic OCR endpoint.
from ocr_routes import router as ocr_router

app.include_router(ocr_router)
