#!/usr/bin/env bash
# check-latest.sh - build the image from the floating latest bases
# (golang:alpine builder + alpine:latest runtime, unpinned apk
# packages), print the versions that picked up, and smoke-test the
# running server.
#
# CI (.github/workflows/update-deps.yml) runs this every two weeks and
# republishes the image to GHCR when it passes. A failure fails the
# workflow, so breakage from a new upstream Alpine, Go or btrfs release
# shows up in Actions instead of in a user's pull.
#
# Requirements: docker, curl. Overrides: IMAGE=..., PORT=... (host port).

set -euo pipefail

cd "$(dirname "$0")/.."
IMAGE=${IMAGE:-btrfs-webui:latest-check}
PORT=${PORT:-18080}
CONTAINER=btrfs-check

for tool in docker curl; do
    command -v "$tool" >/dev/null || { echo "error: $tool is required" >&2; exit 1; }
done

echo "==> Building $IMAGE from latest bases"
docker build -t "$IMAGE" .

docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$CONTAINER" \
    -e PASSWORD=ci-smoke-password \
    -p "${PORT}:8080" \
    "$IMAGE" >/dev/null
trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1 || true' EXIT

echo "==> Versions picked up from latest"
docker exec "$CONTAINER" sh -c \
    'grep PRETTY_NAME /etc/os-release; btrfs --version | head -1; smartctl --version | head -1'

echo "==> Waiting for the server"
for _ in $(seq 1 20); do
    curl -fsS -o /dev/null "http://127.0.0.1:${PORT}/" && break
    sleep 2
done

echo "==> Forged old cookie must be rejected"
code=$(curl -sS -o /dev/null -w '%{http_code}' \
    -H 'Cookie: session_token=valid_session' \
    "http://127.0.0.1:${PORT}/api/config")
test "$code" = 401

echo "==> Real login must work"
curl -sSf -c /tmp/btrfs-check-jar -X POST -d 'password=ci-smoke-password' \
    "http://127.0.0.1:${PORT}/api/login" | grep -q success
code=$(curl -sS -b /tmp/btrfs-check-jar -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:${PORT}/api/config")
test "$code" = 200

echo "check-latest: OK"
