#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SSE_PORT="18085"
POST_PORT="18086"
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

extract_id_from_body() {
  php -r '$j=json_decode(file_get_contents($argv[1]), true); if(!is_array($j) || !isset($j["message"]["id"])) { exit(2); } echo (int)$j["message"]["id"];' "$1"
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

TOKEN_BEFORE="before-query-$(date +%s)-$RANDOM"
TOKEN_AFTER="after-query-$(date +%s)-$RANDOM"

HTTP_CODE="$(curl -sS -o "${POST_BODY_FILE}" -w "%{http_code}" -X POST "${POST_BASE_URL}/api/messages" -H "Content-Type: application/json" -d '{"sender":"reconnect-query-writer","message":"'"${TOKEN_BEFORE}"'"}')"
assert_eq "${HTTP_CODE}" "201" "POST before query reconnect status"
LAST_ID="$(extract_id_from_body "${POST_BODY_FILE}")"

curl -sS -N --max-time 8 "${SSE_BASE_URL}/api/sse?user=reconnect-query-test&lastEventId=${LAST_ID}" > "${SSE_FILE}" 2>/dev/null &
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
  fail "Query reconnect SSE client did not receive connected event"
fi

HTTP_CODE="$(curl -sS -o "${POST_BODY_FILE}" -w "%{http_code}" -X POST "${POST_BASE_URL}/api/messages" -H "Content-Type: application/json" -d '{"sender":"reconnect-query-writer","message":"'"${TOKEN_AFTER}"'"}')"
assert_eq "${HTTP_CODE}" "201" "POST after query reconnect status"

wait "${SSE_CURL_PID}" || true
SSE_CURL_PID=""

if grep -q "${TOKEN_BEFORE}" "${SSE_FILE}"; then
  fail "Query reconnect stream replayed an already acknowledged message"
fi

if ! grep -q "${TOKEN_AFTER}" "${SSE_FILE}"; then
  fail "Query reconnect stream did not include the new message after lastEventId"
fi

echo "[PASS] Reconnect with lastEventId query skips old and receives new messages"
echo "All query reconnect E2E tests passed."