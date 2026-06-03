#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

cd "${ROOT_DIR}"

echo "[RUN] integration"
./tests/integration.sh

echo "[RUN] e2e parallel"
./tests/e2e_parallel.sh

echo "[RUN] e2e reconnect header"
./tests/e2e_reconnect.sh

echo "[RUN] e2e reconnect query"
./tests/e2e_reconnect_query.sh

echo "[PASS] All test suites passed."