
FROM python:3.12-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    YOLO_CONFIG_DIR=/tmp/ultralytics \
    PIP_DEFAULT_TIMEOUT=300 \
    PIP_RETRIES=8

ARG TORCH_VERSION=2.15.0
ARG TORCHVISION_VERSION=0.29.2

WORKDIR /app

RUN useradd --create-home --uid 10001 mmdb

# Required by the official CPU whisper.cpp Linux runtime mounted read-only at
# runtime. Keep the package set minimal and remove apt metadata in the layer.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt requirements-ocr.txt requirements-depth.txt requirements-paddleocr.txt ./

RUN python -m pip install --no-cache-dir \
        "torch==${TORCH_VERSION}" "torchvision==${TORCHVISION_VERSION}" \
        --index-url https://download.pytorch.org/whl/cpu \
    && python -m pip install --no-cache-dir -r requirements.txt

RUN python -m pip install --no-cache-dir -r requirements-ocr.txt

RUN python -m pip install --no-cache-dir -r requirements-depth.txt

RUN python -m pip install --no-cache-dir -r requirements-paddleocr.txt

COPY --chown=mmdb:mmdb . .

USER mmdb

EXPOSE 8000/tcp

CMD ["python", "-m", "uvicorn", "api_app:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-server-header"]
