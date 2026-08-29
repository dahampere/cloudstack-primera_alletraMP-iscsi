#!/usr/bin/env bash
# Source site config. Override with ENV_FILE=/path/to/file.
_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
_file="${ENV_FILE:-${_root}/config/environment.local}"
if [ ! -f "${_file}" ]; then
    echo "Missing ${_file}" >&2
    echo "Copy config/environment.example to config/environment.local and fill in." >&2
    return 1 2>/dev/null || exit 1
fi
set -a
# shellcheck disable=SC1090
. "${_file}"
set +a
