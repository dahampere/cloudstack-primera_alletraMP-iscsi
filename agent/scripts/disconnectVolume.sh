#!/usr/bin/env bash
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.

# Args: <wwid> [--stale-cleanup | --stale-connect]
# Flushes this WWID only. Never logs out of an iSCSI target (one target, many LUNs).
# CloudStack passes only <wwid>. cleanStaleMaps.sh adds --stale-cleanup, which
# re-checks that the map is unused and still has no paths, and skips the settle delay.
# connectVolume.sh adds --stale-connect, which removes an unused map that has no
# active paths or fails a live probe, without waiting for a no_path_retry
# countdown, so a dead leftover map can be rediscovered. That mode exits 3
# when it keeps the map.

WWID_IN=${1:?"WWID required"}
MODE=${2:-detach}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=multipath-common.sh
. "${SCRIPT_DIR}/multipath-common.sh"

MAP_WWID=$(mp_normalize_map_wwid "${WWID_IN}") || {
    echo "$(date): Refusing to remove '${WWID_IN}': not a WWID"
    logger -t CS_SCSI_VOL_REMOVE "refusing invalid WWID '${WWID_IN}'"
    exit 1
}
SLEEP_AFTER=$(mp_prop 'multimap.disconnect.settle.secs' '10')
FLUSH_TRIES=5
case "${MODE}" in
    --stale-cleanup) SLEEP_AFTER=0; FLUSH_TRIES=1 ;;
    --stale-connect) SLEEP_AFTER=0; FLUSH_TRIES=3 ;;
esac

echo "$(date): Removing ${MAP_WWID}"

mp_ensure_multipathd || {
    echo "$(date): Multipathd is NOT running and cannot be started."
    logger -t "CS_SCSI_VOL_REMOVE" "${MAP_WWID} cannot be disconnected; multipathd is down"
    exit 1
}

case "${MODE}" in
    --stale-cleanup|--stale-connect)
        mp_is_supported "${MAP_WWID}" || {
            echo "$(date): ${MAP_WWID} is not a supported vendor; keeping it"
            exit 0
        }
        if ! mp_try_lock "${MAP_WWID}"; then
            echo "$(date): ${MAP_WWID} is being removed by another process"
            [ "${MODE}" = "--stale-cleanup" ] && exit 0
            exit 1
        fi
        ;;
esac

DM_NAME=$(mp_find_dm "${MAP_WWID}") || {
    logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} has no active map"
    # No map carries this WWID, so a leftover symlink is dangling or points elsewhere.
    mp_drop_wwid_mapper "${MAP_WWID}" ""
    echo "$(date): ${MAP_WWID} has no active map"
    exit 0
}

if [ "${MODE}" = "--stale-cleanup" ]; then
    if ! mp_list_maps | mp_stale_candidates | grep -qx "${MAP_WWID}" || mp_dm_in_use "${DM_NAME}"; then
        echo "$(date): ${MAP_WWID} is no longer a cleanup candidate; keeping it"
        exit 0
    fi
fi

# connectVolume.sh re-evaluates a map that is kept here.
if [ "${MODE}" = "--stale-connect" ]; then
    if mp_dm_in_use "${DM_NAME}" || ! mp_map_stale "${DM_NAME}" "${MAP_WWID}" \
            || mp_dm_in_use "${DM_NAME}"; then
        echo "$(date): ${MAP_WWID} is no longer an unused dead map; keeping it"
        exit 3
    fi
fi

ALIAS=$(mp_dm_alias "${DM_NAME}")
SLAVE_DEVS=$(mp_dm_slaves "${DM_NAME}")

# multipath -f needs the map name, which differs from the WWID with friendly names.
i=0
while [ -n "${ALIAS}" ] && [ "${i}" -lt "${FLUSH_TRIES}" ]; do
    [ "${i}" -gt 0 ] && sleep 1
    multipath -f "${ALIAS}" >/dev/null 2>&1 || true
    mp_find_dm "${MAP_WWID}" >/dev/null || break
    i=$((i + 1))
done

# Never pull paths out from under a map that is still present.
if mp_find_dm "${MAP_WWID}" >/dev/null; then
    logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} (${ALIAS}) could not be flushed; paths left in place"
    echo "$(date): ${MAP_WWID} (${ALIAS}) could not be flushed"
    # CloudStack treats non-zero as a failed detach; keep its historical contract.
    case "${MODE}" in
        --stale-cleanup|--stale-connect) exit 1 ;;
    esac
    exit 0
fi

mp_drop_wwid_mapper "${MAP_WWID}" "${ALIAS}"

for dev in ${SLAVE_DEVS}; do
    if mp_delete_path "${dev}"; then
        logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} removed path ${dev}"
    else
        logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} could not remove path ${dev}"
    fi
done

# Do not run iscsiadm logout — other volumes may share the session.

logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} purged"
[ "${SLEEP_AFTER}" = "0" ] || sleep "${SLEEP_AFTER}"
echo "$(date): ${MAP_WWID} removed"
exit 0
