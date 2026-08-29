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

# Args: <wwid>
# Flushes this WWID only. Never logs out of an iSCSI target (one target, many LUNs).

WWID_IN=${1:?"WWID required"}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=multipath-common.sh
. "${SCRIPT_DIR}/multipath-common.sh"

MAP_WWID=$(mp_normalize_map_wwid "${WWID_IN}")
SLEEP_AFTER=$(mp_prop 'multimap.disconnect.settle.secs' '10')

echo "$(date): Removing ${MAP_WWID}"

mp_ensure_multipathd || {
    echo "$(date): Multipathd is NOT running and cannot be started."
    logger -t "CS_SCSI_VOL_REMOVE" "${MAP_WWID} cannot be disconnected; multipathd is down"
    exit 1
}

DM_PATH=$(mp_resolve_block "${MAP_WWID}" || true)
DM_NAME=""
SLAVE_DEVS=""
if [ -n "${DM_PATH}" ]; then
    DM_NAME=$(basename "$(readlink -f "${DM_PATH}")")
    for dev in $(ls "/sys/block/${DM_NAME}/slaves/" 2>/dev/null); do
        SLAVE_DEVS="${SLAVE_DEVS} ${dev}"
    done
else
    logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} has no active map"
    dmsetup remove "/dev/mapper/${MAP_WWID}" 2>/dev/null || true
fi

# Drop the CloudStack WWID symlink if we created one; do not touch alias names.
if [ -L "/dev/mapper/${MAP_WWID}" ]; then
    rm -f "/dev/mapper/${MAP_WWID}"
fi

multipath -f "${MAP_WWID}" 2>/dev/null || true

if [ -n "${SLAVE_DEVS}" ]; then
    for dev in ${SLAVE_DEVS}; do
        multipathd del path "/dev/${dev}" 2>/dev/null || true
        echo "1" > "/sys/block/${dev}/device/delete" 2>/dev/null || true
        logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} removed path ${dev}"
    done
fi

# Do not run iscsiadm logout — other volumes may share the session.

logger -t CS_SCSI_VOL_REMOVE "${MAP_WWID} purged"
sleep "${SLEEP_AFTER}"
echo "$(date): ${MAP_WWID} removed"
exit 0
