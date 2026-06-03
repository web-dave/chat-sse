#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SSE_PORT="18081"
POST_PORT="18082"
SSE_BASE_URL="http://127.0.0.1:${SSE_PORT}"
POST_BASE_URL="http://127.0.0.1:${POST_PORT}"
TMP_DIR="$(mktemp -d)"
SSE_SERVER_LOG="${TMP_DIR}/sse-server.log"
POST_SERVER_LOG="${TMP_DIR}/post-server.log"
POST_BODY_FILE="${TMP_DIR}/post-body.json"
SSE_FILE="${TMP_DIR}/sse.out"
DATA_FILE="${ROOT_DIR}/data/messages.ndjson"
BACKUP_FILE="${TMP_DIR}/messages.ndjson.bak"

SSE_SERVER_PID=""
POST_SERVER_PID=""
SSE_CURL_PID=""

cleanup() {
  if [[ -n "${SSE_CURL_PID}" ]]; then
    kill "${SSE_CURL_PID}" >/dev/null 2>&1 || true
    wait "${SSE_CURL_PID}" >/dev/null 2>&1 || true
  fi

  if [[ -n "${SSE_SERVER_PID}" ]]; then
    kill "${SSE_SERVER_PID}" >/dev/null 2>&1 || true
    wait "${SSE_SERVER_PID}" >/dev/null 2>&1 || true
  fi

  if [[ -n "${POST_SERVER_PID}" ]]; then
    kill "${POST_SERVER_PID}" >/dev/null 2>&1 || true
    wait "${POST_SERVER_PID}" >/dev/null 2>&1 || true
  fi

  if [[ -f "${BACKUP_FILE}" ]]; then
    mv "${BACKUP_FILE}" "${DATA_FILE}"
  fi

  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

fail() {
  echo "[FAIL] $1"
  echo "--- sse-server.log ---"
  cat "${SSE_SERVER_LOG}" || true
  echo "--- post-server.log ---"
  cat "${POST_SERVER_LOG}" || true
  echo "--- post-body ---"
  cat "${POST_BODY_FILE}" || true
  echo "--- sse ---"
  cat "${SSE_FILE}" || true
  exit 1
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local message="$3"
  if [[ "${actual}" != "${expected}" ]]; then
    fail "${message}: expected '${expected}', got '${actual}'"
  fi
}

if [[ -f "${DATA_FILE}" ]]; then
  cp "${DATA_FILE}" "${BACKUP_FILE}"
  : > "${DATA_FILE}"
fi

cd "${ROOT_DIR}"
php -S 127.0.0.1:${SSE_PORT} index.php >"${SSE_SERVER_LOG}" 2>&1 &
SSE_SERVER_PID="$!"

php -S 127.0.0.1:${POST_PORT} index.php >"${POST_SERVER_LOG}" 2>&1 &
POST_SERVER_PID="$!"

curl -sS --retry 20 --retry-connrefused --retry-delay 0 --max-time 1 "${SSE_BASE_URL}/" >/dev/null 2>&1 || fail "SSE server did not start"
curl -sS --retry 20 --retry-connrefused --retry-delay 0 --max-time 1 "${POST_BASE_URL}/" >/dev/null 2>&1 || fail "POST server did not start"

TOKEN="parallel-$(date +%s)-$RANDOM"

curl -sS -N --max-time 8 "${SSE_BASE_URL}/api/sse?user=parallel-test" > "${SSE_FILE}" 2>/dev/null &
SSE_CURL_PID="$!"

CONNECTED="0"
for _ in {1..40}; do
  if grep -q "event: connected" "${SSE_FILE}" 2>/dev/null; then
    CONNECTED="1"
    break
  fi
  sleep 0.1
done

if [[ "${CONNECTED}" != "1" ]]; then
  fail "SSE client did not receive connected event"
fi

HTTP_CODE="$(curl -sS -o "${POST_BODY_FILE}" -w "%{http_code}" -X POST "${POST_BASE_URL}/api/messages" -H "Content-Type: application/json" -d '{"sender":"parallel-writer","message":"'"${TOKEN}"'"}')"
assert_eq "${HTTP_CODE}" "201" "POST /api/messages status on writer server"

wait "${SSE_CURL_PID}" || true
SSE_CURL_PID=""

if ! grep -q "${TOKEN}" "${SSE_FILE}"; then
  fail "SSE stream from server A did not include message written via server B"
fi

echo "[PASS] Two-process parallel SSE/POST flow works"
echo "All parallel E2E tests passed."