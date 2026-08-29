#!/usr/bin/env bash
# Alletra/Primera WSAPI v1 helper. URL and credentials from environment.local.
# Usage: alletra-wsapi.sh GET|POST|PUT|DELETE <path> [json-body]
# Path is relative to ALLETRA_WSAPI_URL (e.g. /system, /hosts, /volumes).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "${ROOT}/scripts/load-env.sh"

: "${ALLETRA_WSAPI_URL:?set ALLETRA_WSAPI_URL in config/environment.local}"
: "${ALLETRA_USERNAME:?}"
: "${ALLETRA_PASSWORD:?}"

METHOD=${1:?method}
PATH_IN=${2:?path}
BODY=${3:-}

BASE=${ALLETRA_WSAPI_URL%/}
if [[ "${PATH_IN}" != /* ]]; then
    PATH_IN="/${PATH_IN}"
fi

CURL=(curl --http1.1 -sS)
if [ "${ALLETRA_SKIP_TLS:-true}" = "true" ]; then
    CURL+=(-k)
fi

SESSION=$("${CURL[@]}" -X POST "${BASE}/credentials" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json' \
    -d "{\"user\":\"${ALLETRA_USERNAME}\",\"password\":\"${ALLETRA_PASSWORD}\"}")

KEY=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("key",""))' <<<"${SESSION}")
if [ -z "${KEY}" ]; then
    echo "WSAPI login failed: ${SESSION}" >&2
    exit 1
fi

ARGS=("${CURL[@]}" -X "${METHOD}" "${BASE}${PATH_IN}" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json' \
    -H "X-HP3PAR-WSAPI-SessionKey: ${KEY}")
if [ -n "${BODY}" ]; then
    ARGS+=(-d "${BODY}")
fi
"${ARGS[@]}"
echo
# best-effort logout
"${CURL[@]}" -X DELETE "${BASE}/credentials/${KEY}" \
    -H "X-HP3PAR-WSAPI-SessionKey: ${KEY}" >/dev/null 2>&1 || true
