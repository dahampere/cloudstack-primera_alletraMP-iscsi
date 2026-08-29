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

MAP_WWID=$(mp_normalize_map_wwid "${WWID_IN}")
WAIT_SECS=$(mp_prop 'multimap.disk.wait.secs' '240')
INCOMING_OUI=$(echo "${MAP_WWID}" | cut -c2-7)

mp_ensure_multipathd || {
    echo "$(date): Multipathd is NOT running and cannot be started."
    logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} cannot be mapped; multipathd is down"
    exit 1
}

echo "$(date): Looking for ${MAP_WWID} on lun ${LUN} (oui ${INCOMING_OUI})"
logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} awaiting disk (lun ${LUN})"

deadline=$(( $(date +%s) + WAIT_SECS ))
found=0
while [ "$(date +%s)" -le "${deadline}" ]; do
    if mp_resolve_block "${MAP_WWID}" >/dev/null; then
        found=1
        break
    fi
    echo "$(date): ${MAP_WWID} not visible yet, scanning"
    mp_scan_lun "${LUN}"
    mp_reconfigure
    if mp_resolve_block "${MAP_WWID}" >/dev/null; then
        found=1
        break
    fi
    sleep 5
done

if [ "${found}" != "1" ]; then
    echo "$(date): Timed out waiting for ${MAP_WWID} after ${WAIT_SECS}s"
    logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} not found after ${WAIT_SECS}s"
    exit 1
fi

mp_ensure_wwid_mapper "${MAP_WWID}" || true

resolved=$(mp_resolve_block "${MAP_WWID}")
echo "$(date): Rescanning slaves for current size"
for device in $(multipath -ll "${MAP_WWID}" 2>/dev/null | awk '/^[|`+-]/ { next } /^  / { print $2 }'); do
    if [ -e "/sys/block/${device}/device/rescan" ]; then
        echo "1" > "/sys/block/${device}/device/rescan"
    elif [ -e "/sys/bus/scsi/drivers/sd/${device}/rescan" ]; then
        echo "1" > "/sys/bus/scsi/drivers/sd/${device}/rescan"
    fi
done
sleep 2
mp_reconfigure

delete_needed=false
for dev in $(multipath -l "${MAP_WWID}" 2>/dev/null | grep failed | awk '{print $3}'); do
    logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} removing faulty path ${dev}"
    echo 1 > "/sys/block/${dev}/device/delete" 2>/dev/null || true
    delete_needed=true
done
if [ "${delete_needed}" = "true" ]; then
    sleep 5
    mp_reconfigure
fi

multipath -l "${MAP_WWID}"
logger -t "CS_SCSI_VOL_FIND" "${MAP_WWID} available at ${resolved}"
echo "$(date): Complete - ${MAP_WWID} at ${resolved}"
exit 0
