#!/usr/bin/env bash
# CloudStack API helper. Prefers API key/secret from environment.local.
# Usage: acs-api.sh <command> [param=value ...]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "${ROOT}/scripts/load-env.sh"
exec python3 "${ROOT}/scripts/acs_api.py" "$@"
