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

#############################################################################################
#
# Clean unused 3PAR/Alletra multipath maps that have 0 active paths.
# Maps are selected by WWID, so friendly names (mpathX) work. A map that is
# still open (for example held by QEMU) is left alone. Idle partition
# mappings added by kpartx do not count as use.
#
#############################################################################################

SCRIPT_NAME=$(basename "$0")

if [[ $(pgrep -f ${SCRIPT_NAME}) != "$$" ]]; then
        echo "Another instance of ${SCRIPT_NAME} is already running! Exiting"
        exit
fi


SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=multipath-common.sh
. "${SCRIPT_DIR}/multipath-common.sh"

# The agent kills this script after multimap.cleanup.timeout.secs (read from
# agent.properties only). Stop starting new removals well before that so a
# removal is not cut off halfway. Remaining maps wait for the next run.
AGENT_TIMEOUT=$(grep -E '^[[:space:]]*multimap.cleanup.timeout.secs=' /etc/cloudstack/agent/agent.properties 2>/dev/null | tail -1 | cut -d= -f2 | tr -d '[:space:]')
[[ "${AGENT_TIMEOUT}" =~ ^[0-9]+$ ]] || AGENT_TIMEOUT=4
BUDGET=$(( AGENT_TIMEOUT / 2 ))

MAPS=$(mp_list_maps) || {
    echo "Cannot list multipath maps; skipping cleanup"
    exit 0
}

SECONDS=0
ATTEMPTED=0
for WWID in $(printf '%s\n' "${MAPS}" | mp_stale_candidates); do
    DM=$(mp_find_dm "${WWID}") || continue
    if mp_dm_in_use "${DM}"; then
        echo "${WWID} (${DM}) has no active paths but is in use; keeping it"
        continue
    fi
    if [ "${ATTEMPTED}" -gt 0 ] && [ "${SECONDS}" -ge "${BUDGET}" ]; then
        echo "Cleanup time budget used; continuing next run"
        break
    fi
    ATTEMPTED=$((ATTEMPTED + 1))
    "${SCRIPT_DIR}/disconnectVolume.sh" "${WWID}" --stale-cleanup
done

exit 0
