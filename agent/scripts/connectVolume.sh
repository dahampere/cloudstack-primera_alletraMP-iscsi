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

# Args (from KVM MultipathSCSIAdapterBase): <lun> <wwid>
# Discovers iSCSI and/or FC from sysfs. Does not log in or log out of targets.
# Does not assume mapper aliases, portal IPs, target IQNs, or host-sets.

LUN=${1:?"LUN required"}
WWID_IN=${2:?"WWID required"}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=multipath-common.sh
. "${SCRIPT_DIR}/multipath-common.sh"

MAP_WWID=$(mp_normalize_map_wwid "${WWID_IN}") || {
    echo "$(date): Refusing to connect '${WWID_IN}': not a WWID"
    logger -t "CS_SCSI_VOL_FIND" "refusing invalid WWID '${WWID_IN}'"
    exit 1
}
WAIT_SECS=$(mp_prop 'multimap.disk.wait.secs' '240')
# The agent kills an attempt after 30s and then retries. Stop discovering in
# time to check or remove the map, so one attempt takes about 20s.
[[ "${WAIT_SECS}" =~ ^[0-9]+$ ]] && [ "${WAIT_SECS}" -le 12 ] || WAIT_SECS=12
SECONDS=0
INCOMING_OUI=$(echo "${MAP_WWID}" | cut -c3-8)

mp_ensure_multipathd || {
    echo "$(date): Multipathd is NOT running and cannot be started."
    logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} cannot be mapped; multipathd is down"
    exit 1
}

echo "$(date): Looking for ${MAP_WWID} on lun ${LUN} (oui ${INCOMING_OUI})"
logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} awaiting disk (lun ${LUN})"

# The agent only logs stderr from a failed connect.
fail() {
    echo "$(date): $1" >&2
    logger -t "CS_SCSI_VOL_FIND" "$1"
    exit 1
}

# Like mp_dm_in_use, but gives a passing udev probe time to finish.
settled_in_use() {
    local i
    for i in 1 2; do
        mp_dm_in_use "$1" || return 1
        sleep 1
    done
    mp_dm_in_use "$1"
}

# Remove this volume's unused stale map. 0 = gone or usable again, 1 = failed.
# Exit 3 from disconnectVolume.sh means its re-check kept the map.
drop_stale() {
    local dm rc tries=0
    while :; do
        rc=0
        "${SCRIPT_DIR}/disconnectVolume.sh" "${MAP_WWID}" --stale-connect || rc=$?
        [ "${rc}" = "3" ] || return "${rc}"
        sleep 1
        dm=$(mp_find_dm "${MAP_WWID}") || return 0
        mp_map_stale "${dm}" "${MAP_WWID}" || return 0
        settled_in_use "${dm}" && return 0
        tries=$((tries + 1))
        [ "${tries}" -lt 2 ] || return 1
    done
}

# Fail without leaving an unused stale map for callers that ignore our exit code.
# Pass "failed" when removal was already attempted and did not succeed.
fail_stale() {
    local dm rc=1
    if mp_is_supported "${MAP_WWID}"; then
        if [ -z "${2:-}" ]; then
            rc=0
            "${SCRIPT_DIR}/disconnectVolume.sh" "${MAP_WWID}" --stale-connect || rc=$?
        fi
        if [ "${rc}" != "0" ] && dm=$(mp_find_dm "${MAP_WWID}") && ! settled_in_use "${dm}" \
                && { [ "${rc}" != "3" ] || mp_map_stale "${dm}" "${MAP_WWID}"; }; then
            mp_drop_wwid_mapper "${MAP_WWID}" "$(mp_dm_alias "${dm}")"
        fi
    fi
    fail "$1"
}

# A map can outlive its export, because CloudStack does not always disconnect
# disks when a VM stops. Replace an unused stale one before discovery.
if mp_is_supported "${MAP_WWID}" && DM_NAME=$(mp_find_dm "${MAP_WWID}"); then
    if mp_map_stale "${DM_NAME}" "${MAP_WWID}"; then
        if ! settled_in_use "${DM_NAME}"; then
            echo "$(date): ${MAP_WWID} has an unused stale map, replacing it"
            logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} replacing unused stale map ${DM_NAME}"
            drop_stale || fail_stale "${MAP_WWID} stale map ${DM_NAME} could not be removed" failed
        fi
    elif [[ "${LUN}" =~ ^[0-9]+$ ]] && ! mp_dm_in_use "${DM_NAME}" \
            && ! mp_map_on_lun "${DM_NAME}" "${LUN}" \
            && mp_map_alive_off_lun "${DM_NAME}" "${MAP_WWID}" "${LUN}"; then
        # CloudStack can pass an outdated LUN, so a working map is kept.
        logger -t "CS_SCSI_VOL_FIND" "WARN: ${MAP_WWID} answers on another LUN than ${LUN}; keeping map"
    fi
fi

# Clear other volumes' dead leftovers off the LUN, or a scan cannot add to it.
free_lun() {
    local dev other dm rc seen=" "
    [[ "${LUN}" =~ ^[0-9]+$ ]] || return 0
    mp_other_active_map "" >/dev/null || return 0   # likely a storage outage
    for dev in $(mp_paths_on_lun "${LUN}"); do
        [ "${SECONDS}" -lt 12 ] || return 0
        other=$(mp_path_wwid "${dev}") || continue
        [ "${other}" != "${MAP_WWID}" ] && mp_is_supported "${other}" || continue
        case "${seen}" in *" ${other} "*) continue ;; esac
        seen="${seen}${other} "
        if dm=$(mp_find_dm "${other}"); then
            mp_dm_in_use "${dm}" && continue
            mp_map_stale "${dm}" "${other}" || continue
            logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} clearing ${other} from lun ${LUN}"
            "${SCRIPT_DIR}/disconnectVolume.sh" "${other}" --stale-connect || true
            continue
        fi
        seen=${seen%"${other} "}
        mp_try_lock "${other}" || { mp_unlock; continue; }
        rc=0
        mp_probe_path "${dev}" "${other}" || rc=$?
        # Distrust silence unless a working map answers the same probe.
        if [ "${rc}" = 1 ] && ! mp_probe_trusted "${other}"; then
            rc=2
        fi
        if { [ "${rc}" = 1 ] || [ "${rc}" = 3 ]; } && ! mp_find_dm "${other}" >/dev/null \
                && ! mp_path_in_use "${dev}" && mp_delete_path "${dev}"; then
            logger -t "CS_SCSI_VOL_REMOVE" "${other} removed orphan path ${dev} on lun ${LUN}"
        fi
        mp_unlock
    done
}

found=0
while :; do
    if mp_resolve_block "${MAP_WWID}" >/dev/null; then
        found=1
        break
    fi
    echo "$(date): ${MAP_WWID} not visible yet, scanning"
    mp_is_supported "${MAP_WWID}" && free_lun
    mp_scan_lun "${LUN}"
    mp_reconfigure
    if mp_resolve_block "${MAP_WWID}" >/dev/null; then
        found=1
        break
    fi
    left=$((WAIT_SECS - SECONDS))
    [ "${left}" -gt 0 ] || break
    [ "${left}" -le 5 ] || left=5
    sleep "${left}"
    [ "${SECONDS}" -lt "${WAIT_SECS}" ] || break
done

if [ "${found}" != "1" ]; then
    logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} not found after ${WAIT_SECS}s"
    echo "$(date): ${MAP_WWID} not found after ${WAIT_SECS}s; the agent will retry" >&2
    exit 1
fi

mp_ensure_wwid_mapper "${MAP_WWID}" || true

DM_NAME=$(mp_find_dm "${MAP_WWID}") || fail "${MAP_WWID} disappeared after discovery"
echo "$(date): Rescanning slaves for current size"
for device in $(mp_dm_slaves "${DM_NAME}"); do
    if [ -e "/sys/block/${device}/device/rescan" ]; then
        echo "1" 2>/dev/null > "/sys/block/${device}/device/rescan" || true
    fi
done
sleep 2
mp_reconfigure

# Success on an unused map requires an active path. Individual failed paths are
# left to multipathd, and a map that a running guest holds is never disturbed.
waited=0
while :; do
    # multipathd reconfigure can recreate the map.
    DM_NAME=$(mp_find_dm "${MAP_WWID}") || fail "${MAP_WWID} disappeared after discovery"
    if ! ACTIVE=$(mp_active_paths "${MAP_WWID}"); then
        DM_NAME=$(mp_find_dm "${MAP_WWID}") || fail "${MAP_WWID} disappeared after discovery"
        logger -t "CS_SCSI_VOL_FIND" "WARN: ${MAP_WWID} active path count unavailable; accepting map"
        break
    fi
    [ "${ACTIVE}" = "0" ] || break
    if mp_dm_in_use "${DM_NAME}" && settled_in_use "${DM_NAME}"; then
        logger -t "CS_SCSI_VOL_FIND" "WARN: ${MAP_WWID} is mapped but has no active paths"
        break
    fi
    { [ "${waited}" -lt 5 ] && [ "${SECONDS}" -lt 17 ]; } || fail_stale "${MAP_WWID} was mapped but no path became active"
    sleep 1
    waited=$((waited + 1))
done

# Refresh the overlay symlink.
mp_ensure_wwid_mapper "${MAP_WWID}" || true
resolved=$(mp_resolve_block "${MAP_WWID}") || fail "${MAP_WWID} disappeared after discovery"

multipath -l "${MAP_WWID}"
logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} available at ${resolved}"
echo "$(date): Complete - ${MAP_WWID} at ${resolved}"
exit 0
