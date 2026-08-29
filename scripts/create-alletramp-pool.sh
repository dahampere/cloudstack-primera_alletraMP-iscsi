#!/usr/bin/env bash
# Create an ACS primary pool with provider AlletraMP.
# All site values come from config/environment.local (or ENV_FILE).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "${ROOT}/scripts/load-env.sh"

: "${ALLETRA_USERNAME:?set ALLETRA_USERNAME in config/environment.local}"
: "${ALLETRA_PASSWORD:?set ALLETRA_PASSWORD in config/environment.local}"
: "${ALLETRA_WSAPI_URL:?set ALLETRA_WSAPI_URL in config/environment.local}"
: "${ALLETRA_CPG:?set ALLETRA_CPG in config/environment.local}"
: "${ALLETRA_HOSTSET:?set ALLETRA_HOSTSET in config/environment.local}"
: "${ACS_ZONE_ID:?set ACS_ZONE_ID in config/environment.local}"
: "${ACS_POD_ID:?set ACS_POD_ID in config/environment.local}"
: "${ACS_CLUSTER_ID:?set ACS_CLUSTER_ID in config/environment.local}"

POOL_NAME=${ACS_POOL_NAME:-alletramp}
TAGS=${ACS_POOL_TAGS:-alletramp}
CAPACITY=${ACS_POOL_CAPACITY_BYTES:-1099511627776}
SKIP=${ALLETRA_SKIP_TLS:-true}

BASE=${ALLETRA_WSAPI_URL%%\?*}
BASE=${BASE%/}
QUERY="cpg=${ALLETRA_CPG}&hostset=${ALLETRA_HOSTSET}"
if [ "${SKIP}" = "true" ]; then
    QUERY="${QUERY}&api_skiptlsvalidation=true"
fi
if [ -n "${ACS_POOL_URL_EXTRA:-}" ]; then
    QUERY="${QUERY}&${ACS_POOL_URL_EXTRA}"
fi
URL="${BASE}?${QUERY}"

exec python3 "${ROOT}/scripts/acs_api.py" createStoragePool \
  "name=${POOL_NAME}" \
  provider=AlletraMP \
  hypervisor=KVM \
  scope=cluster \
  "zoneid=${ACS_ZONE_ID}" \
  "podid=${ACS_POD_ID}" \
  "clusterid=${ACS_CLUSTER_ID}" \
  "tags=${TAGS}" \
  managed=true \
  "capacitybytes=${CAPACITY}" \
  "url=${URL}" \
  "details[0].api_username=${ALLETRA_USERNAME}" \
  "details[1].api_password=${ALLETRA_PASSWORD}"
