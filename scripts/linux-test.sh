#!/usr/bin/env bash
# Builds and tests the engine and CLI on Linux inside the official Swift image.
# The menu bar app is macOS-only and compiles to a stub here.
set -euo pipefail
cd "$(dirname "$0")/.."
docker run --rm -v "$PWD":/src -w /src swift:6.1 \
  bash -c "swift build --build-path .build-linux ${BUILD_ONLY:+&& exit 0} && swift test --build-path .build-linux ${*}"
