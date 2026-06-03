#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PORT="18080"
BASE_URL="http://127.0.0.1:${PORT}"
TMP_DIR="$(mktemp -d)"
SERVER_LOG="${TMP_DIR}/server.log"
BODY_FILE="${TMP_DIR}/body.json"
SSE_FILE="${TMP_DIR}/sse.out"
DATA_FILE="${ROOT_DIR}/data/messages.ndjson"
BACKUP_FILE="${TMP_DIR}/messages.ndjson.bak"

SERVER_PID=""
SSE_PID=""

cleanup() {
  if [[ -n "${SSE_PID}" ]]; then
    kill "${SSE_PID}" >/dev/null 2>&1 || true
    wait "${SSE_PID}" >/dev/null 2>&1 || true
  fi

  if [[ -n "${SERVER_PID}" ]]; then
    kill "${SERVER_PID}" >/dev/null 2>&1 || true
    wait "${SERVER_PID}" >/dev/null 2>&1 || true
  fi

  if [[ -f "${BACKUP_FILE}" ]]; then
    mv "${BACKUP_FILE}" "${DATA_FILE}"
  fi

  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

fail() {
  echo "[FAIL] $1"
  echo "--- server.log ---"
  cat "${SERVER_LOG}" || true
  echo "--- body ---"
  cat "${BODY_FILE}" || true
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
php -S 127.0.0.1:${PORT} index.php >"${SERVER_LOG}" 2>&1 &
SERVER_PID="$!"

curl -sS --retry 20 --retry-connrefused --retry-delay 0 --max-time 1 "${BASE_URL}/" >/dev/null 2>&1 || fail "Server did not start"

HTTP_CODE="$(curl -sS -o "${BODY_FILE}" -w "%{http_code}" -X POST "${BASE_URL}/api/messages" -H "Content-Type: application/json" -d '{"sender":"alice","message":"hello"}')"
assert_eq "${HTTP_CODE}" "201" "POST /api/messages status"

STATUS_FIELD="$(php -r '$j=json_decode(file_get_contents($argv[1]), true); if(!is_array($j)){fwrite(STDERR,"invalid json"); exit(2);} echo $j["status"] ?? "";' "${BODY_FILE}" 2>/dev/null || true)"
assert_eq "${STATUS_FIELD}" "ok" "POST /api/messages response JSON status"

echo "[PASS] POST /api/messages returns valid JSON"

TOKEN="token-$(date +%s)-$RANDOM"
HTTP_CODE="$(curl -sS -o "${BODY_FILE}" -w "%{http_code}" -X POST "${BASE_URL}/api/messages" -H "Content-Type: application/json" -d '{"sender":"bob","message":"'"${TOKEN}"'"}')"
assert_eq "${HTTP_CODE}" "201" "POST /api/messages status for SSE test"

curl -sS -N --max-time 4 "${BASE_URL}/api/sse?user=tester" > "${SSE_FILE}" 2>/dev/null || true

SSE_PREFIX="$(head -c 16 "${SSE_FILE}" || true)"
if [[ "${SSE_PREFIX}" != "event: connected"* ]]; then
  fail "SSE stream does not start with a valid event frame"
fi

if ! grep -q "${TOKEN}" "${SSE_FILE}"; then
  fail "SSE stream did not contain published message token"
fi

echo "[PASS] SSE receives published message"
echo "All integration tests passed."
