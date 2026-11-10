
FROM python:3.12-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    YOLO_CONFIG_DIR=/tmp/ultralytics

WORKDIR /app

RUN useradd --create-home --uid 10001 mmdb

COPY requirements.txt requirements-ocr.txt ./

RUN python -m pip install --no-cache-dir \
        torch torchvision \
        --index-url https://download.pytorch.org/whl/cpu \
    && python -m pip install --no-cache-dir -r requirements.txt

RUN python -m pip install --no-cache-dir -r requirements-ocr.txt

COPY --chown=mmdb:mmdb . .

USER mmdb

EXPOSE 8000/tcp

CMD ["python", "-m", "uvicorn", "api_app:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-server-header"]
