
FROM golang:1.27.4-bookworm AS builder

WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .

RUN CGO_ENABLED=0 GOOS=linux \
    go build -trimpath -ldflags="-s -w" \
    -o /out/mmdb-backend .

FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       ffmpeg ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 10001 mmdb

COPY --from=builder /out/mmdb-backend /usr/local/bin/mmdb-backend

ENV FFMPEG_PATH=/usr/bin/ffmpeg

USER mmdb

EXPOSE 8080/tcp

CMD ["/usr/local/bin/mmdb-backend"]
