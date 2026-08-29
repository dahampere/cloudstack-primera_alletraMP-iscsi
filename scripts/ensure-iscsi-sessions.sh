#!/usr/bin/env bash
# Discover and log in to iSCSI portals listed in config (not compiled in).
# Does nothing if ISCSI_DISCOVERY_PORTALS is empty.
# Logs in only to ISCSI_TARGET_IQN (required). Never logs out.
# Safe to re-run when sessions already exist.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
if [ -f "${ROOT}/config/environment.local" ]; then
    # shellcheck disable=SC1091
    . "${ROOT}/scripts/load-env.sh"
fi

PORTALS=${ISCSI_DISCOVERY_PORTALS:-}
if [ -z "${PORTALS}" ]; then
    echo "ISCSI_DISCOVERY_PORTALS is empty; not discovering. Sessions:"
    iscsiadm -m session 2>/dev/null || true
    exit 0
fi

TARGET=${ISCSI_TARGET_IQN:-}
if [ -z "${TARGET}" ]; then
    echo "ISCSI_TARGET_IQN is empty; refusing to log in (would hit every discovered node)." >&2
    echo "Set ISCSI_TARGET_IQN to the Alletra/Primera target IQN in config/environment.local" >&2
    iscsiadm -m session 2>/dev/null || true
    exit 1
fi

IFS=', ' read -r -a portal_arr <<< "${PORTALS}"
STARTUP=${ISCSI_NODE_STARTUP:-automatic}

for p in "${portal_arr[@]}"; do
    [ -n "$p" ] || continue
    if [[ "${p}" != *:* ]]; then
        p="${p}:3260"
    fi
    echo "SendTargets ${p}"
    iscsiadm -m discovery -t st -p "${p}" || true
done

iscsiadm -m node -T "${TARGET}" -o update -n node.startup -v "${STARTUP}" 2>/dev/null || true
iscsiadm -m node -T "${TARGET}" --login || true

echo "Sessions:"
iscsiadm -m session
