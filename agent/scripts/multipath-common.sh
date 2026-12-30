#!/usr/bin/env bash
# Shared helpers for CloudStack multipath connect/disconnect/cleanup.
# No site-specific IQNs, portals, hostnames, or host-sets.

# Optional config, first match wins for each key:
#   environment  MULTIMAP_RESCAN_ISCSI, MULTIMAP_DISK_WAIT_SECS, ...
#   /etc/cloudstack/agent/multipath-scsi.properties
#   /etc/cloudstack/agent/agent.properties

_mp_prop_files() {
    echo "/etc/cloudstack/agent/multipath-scsi.properties"
    echo "/etc/cloudstack/agent/agent.properties"
}

mp_prop() {
    local key="$1"
    local def="$2"
    local env_key val f line
    env_key=$(echo "$key" | tr '[:lower:].' '[:upper:]_' | tr -d '-')
    eval "val=\${${env_key}-}"
    if [ -n "${val}" ]; then
        echo "${val}"
        return
    fi
    for f in $(_mp_prop_files); do
        if [ -r "$f" ]; then
            line=$(grep -E "^[[:space:]]*${key}=" "$f" 2>/dev/null | tail -1)
            if [ -n "$line" ]; then
                echo "${line#*=}" | tr -d '\r'
                return
            fi
        fi
    done
    echo "$def"
}

# Normalise a WWN/WWID to the Linux mpath id (NAA with leading 3).
# Accepts only a 32-hex WWN (optionally 0x-prefixed) or "3" + 32-hex.
# Anything else, such as a friendly alias, fails with no output.
mp_normalize_map_wwid() {
    local w digits
    w=$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z')
    w=${w#0x}
    case "${#w}" in
        32) digits=${w} ;;
        33) [ "${w#3}" != "${w}" ] || return 1; digits=${w#3} ;;
        *) return 1 ;;
    esac
    case "${digits}" in
        *[!0123456789abcdef]*) return 1 ;;
    esac
    echo "3${digits}"
}

# Kernel multipath map (dm-N) carrying this WWID. Matching on the dm uuid works
# with friendly names and ignores stale symlinks and raw sd paths.
mp_find_dm() {
    local map_wwid f uuid dir
    map_wwid=$(mp_normalize_map_wwid "$1") || return 1
    for f in /sys/block/dm-*/dm/uuid; do
        [ -r "${f}" ] || continue
        read -r uuid < "${f}" || continue
        if [ "${uuid}" = "mpath-${map_wwid}" ]; then
            dir=${f%/dm/uuid}
            echo "${dir##*/}"
            return 0
        fi
    done
    return 1
}

# Device-mapper name (alias) of a dm-N.
mp_dm_alias() {
    cat "/sys/block/$1/dm/name" 2>/dev/null
}

# SCSI path devices under a dm-N, one per line.
mp_dm_slaves() {
    local s
    for s in "/sys/block/$1/slaves/"*; do
        [ -e "${s}" ] || continue
        echo "${s##*/}"
    done
}

mp_resolve_block() {
    local dm
    dm=$(mp_find_dm "$1") || return 1
    echo "/dev/${dm}"
}

# Rows of "<wwid> <active paths> <alias> <queueing...>".
mp_list_maps() {
    # Separate argv: multipathd quotes any single argument containing spaces.
    multipathd list maps raw format "%w %N %n %Q" 2>/dev/null
}

# Number of active paths multipathd reports for this WWID.
# Fails with no output when multipathd cannot provide a count.
mp_active_paths() {
    local map_wwid maps wwid paths rest
    map_wwid=$(mp_normalize_map_wwid "$1") || return 1
    maps=$(mp_list_maps) || return 1
    while read -r wwid paths rest; do
        [ "${wwid}" = "${map_wwid}" ] || continue
        [[ "${paths}" =~ ^[0-9]+$ ]] || return 1
        echo "${paths}"
        return 0
    done <<< "${maps}"
    return 1
}

# From stdin (mp_list_maps rows) print WWIDs of unused-candidate 3PAR/Alletra
# maps: no active paths and not inside a no_path_retry countdown ("N sec").
mp_stale_candidates() {
    local wwid paths alias queueing map_wwid
    while read -r wwid paths alias queueing; do
        [ "${paths}" = "0" ] || continue
        case "${queueing}" in
            *sec) continue ;;
        esac
        map_wwid=$(mp_normalize_map_wwid "${wwid}") || continue
        case "${map_wwid}" in
            360002ac*) echo "${map_wwid}" ;;
        esac
    done
    return 0
}

# True for 3PAR/Primera/Alletra WWIDs, the only ones removed automatically.
mp_is_supported() {
    case "$1" in
        360002ac*) return 0 ;;
    esac
    return 1
}

# Return the open count of the dm device with this uuid, or fail.
mp_dm_open() {
    local open
    open=$(dmsetup info -c --noheadings -o open -u "$1" 2>/dev/null | tr -d '[:space:]')
    [[ "${open}" =~ ^[0-9]+$ ]] || return 1
    echo "${open}"
}

# True when /sys/block/<dev> has stacked devices.
_mp_has_holders() {
    local h
    for h in "/sys/block/$1/holders/"*; do
        [ -e "${h}" ] || [ -L "${h}" ] && return 0
    done
    return 1
}

# True when dm-N is in use or its state cannot be determined.
# QEMU keeps the device open, which shows in the dm open count.
# kpartx adds partition mappings (uuid partN-mpath-<wwid>) to many VM disks.
# Each adds one to the parent's open count, so idle ones are discounted.
# Any other stacked device, such as LVM, counts as use.
mp_dm_in_use() {
    local dm=$1 h holder uuid part num parts=0 open
    read -r uuid < "/sys/block/${dm}/dm/uuid" 2>/dev/null || return 0
    for h in "/sys/block/${dm}/holders/"*; do
        [ -e "${h}" ] || [ -L "${h}" ] || continue
        holder=${h##*/}
        read -r part < "/sys/block/${holder}/dm/uuid" 2>/dev/null || return 0
        case "${part}" in
            part[0-9]*-"${uuid}") ;;
            *) return 0 ;;
        esac
        num=${part#part}
        num=${num%-"${uuid}"}
        [[ "${num}" =~ ^[0-9]+$ ]] || return 0
        _mp_has_holders "${holder}" && return 0
        [ "$(mp_dm_open "${part}")" = "0" ] || return 0
        parts=$((parts + 1))
    done
    open=$(mp_dm_open "${uuid}") || return 0
    [ "${open}" != "${parts}" ]
}

# --- Live path checks. multipathd's path count can lag several seconds. ---

# Ask a SCSI path directly for its identity.
# 0 = answers as <wwid>, 1 = no answer, 3 = answers as another device,
# 2 = cannot tell.
mp_probe_path() {
    local dev=$1 wwid=$2 id tool=/lib/udev/scsi_id
    case "${dev}" in
        sd*) ;;
        *) return 2 ;;
    esac
    [ -x "${tool}" ] || return 2
    id=$(timeout -k 1 2 "${tool}" -g -u -p 0x83 "/dev/${dev}" 2>/dev/null) || return 1
    id=$(printf '%s' "${id}" | LC_ALL=C tr 'A-Z' 'a-z')
    [ -n "${id}" ] || return 1
    [ "${id}" = "${wwid}" ] && return 0
    [[ "${id}" =~ ^3[0-9a-f]{16,}$ ]] && return 3
    return 2
}

# Probe every path of dm-N in parallel. Same codes as mp_probe_path.
# A path answering as another device makes the whole map stale.
mp_probe_map() {
    local dm=$1 wwid=$2 dev results
    results=$(
        for dev in $(mp_dm_slaves "${dm}"); do
            ( r=0; mp_probe_path "${dev}" "${wwid}" || r=$?; echo "${r}" ) &
        done
        wait
    )
    grep -qx 3 <<< "${results}" && return 3
    grep -qx 0 <<< "${results}" && return 0
    grep -qx 2 <<< "${results}" && return 2
    return 1
}

# WWID of some map other than $1 that multipathd reports with active paths.
mp_other_active_map() {
    local maps wwid paths rest
    maps=$(mp_list_maps) || return 1
    while read -r wwid paths rest; do
        [ "${wwid}" != "$1" ] && mp_is_supported "${wwid}" || continue
        [[ "${paths}" =~ ^[1-9][0-9]*$ ]] || continue
        echo "${wwid}"
        return 0
    done <<< "${maps}"
    return 1
}

# False when other apparently active maps exist but none answers the probe,
# which suggests the probe itself is broken. Maps in use are tried first,
# because idle ones may be leftovers from the same stopped VM.
mp_probe_trusted() {
    local maps wwid paths rest dm held="" idle="" tried=0 nidle=0
    maps=$(mp_list_maps) || return 1
    while read -r wwid paths rest; do
        [ "${wwid}" != "$1" ] && mp_is_supported "${wwid}" || continue
        [[ "${paths}" =~ ^[1-9][0-9]*$ ]] || continue
        dm=$(mp_find_dm "${wwid}") || continue
        if mp_dm_in_use "${dm}"; then
            held="${held} ${wwid}:${dm}"
            tried=$((tried + 1))
            [ "${tried}" -lt 3 ] || break
        elif [ "${nidle}" -lt 3 ]; then
            idle="${idle} ${wwid}:${dm}"
            nidle=$((nidle + 1))
        fi
    done <<< "${maps}"
    tried=0
    for wwid in ${held} ${idle}; do
        mp_probe_map "${wwid#*:}" "${wwid%:*}" && return 0
        tried=$((tried + 1))
        [ "${tried}" -lt 3 ] || break
    done
    [ "${tried}" = "0" ]
}

# True when an existing map no longer reaches its volume: multipathd reports
# no active path, or a live probe fails. Does not check usage.
mp_map_stale() {
    local dm=$1 wwid=$2 active rc=0
    active=$(mp_active_paths "${wwid}") || return 1
    [ "${active}" = "0" ] && return 0
    mp_probe_map "${dm}" "${wwid}" || rc=$?
    [ "${rc}" = "3" ] && return 0
    [ "${rc}" = "1" ] || return 1
    # The probe contradicts multipathd, so check that it works on another map.
    mp_probe_trusted "${wwid}"
}

# LUN number of a SCSI path, taken from its h:c:t:l address.
mp_path_lun() {
    local addr
    addr=$(readlink -f "/sys/block/$1/device" 2>/dev/null) || return 1
    addr=${addr##*/}
    [[ "${addr}" =~ ^[0-9]+:[0-9]+:[0-9]+:([0-9]+)$ ]] || return 1
    echo "${BASH_REMATCH[1]}"
}

# True when dm-N has a path on <lun>.
mp_map_on_lun() {
    local dev
    for dev in $(mp_dm_slaves "$1"); do
        [ "$(mp_path_lun "${dev}")" = "$2" ] && return 0
    done
    return 1
}

# True when some path of dm-N on another LUN still answers as <wwid>.
mp_map_alive_off_lun() {
    local dev lun
    for dev in $(mp_dm_slaves "$1"); do
        lun=$(mp_path_lun "${dev}") || continue
        [ "${lun}" = "$3" ] && continue
        mp_probe_path "${dev}" "$2" && return 0
    done
    return 1
}

# SCSI paths on <lun>.
mp_paths_on_lun() {
    local s dev
    [[ "$1" =~ ^[0-9]+$ ]] || return 0
    for s in /sys/block/sd*; do
        [ -e "${s}" ] || continue
        dev=${s##*/}
        [ "$(mp_path_lun "${dev}")" = "$1" ] && echo "${dev}"
    done
    return 0
}

# WWID the kernel cached for a SCSI path when it was discovered.
mp_path_wwid() {
    local w
    read -r w < "/sys/block/$1/device/wwid" 2>/dev/null || return 1
    [ "${w#naa.}" != "${w}" ] || return 1
    mp_normalize_map_wwid "${w#naa.}"
}

# True when a bare SCSI path (or a kernel partition of it) may be in use.
mp_path_in_use() {
    local dev=$1 node dir nodes="/sys/block/$1" id found rc=0
    for dir in "/sys/block/${dev}/${dev}"*; do
        [ -e "${dir}/dev" ] && nodes="${nodes} ${dir}"
    done
    [ -r /proc/self/mountinfo ] || return 0
    for dir in ${nodes}; do
        node=${dir#/sys/block/}
        _mp_has_holders "${node}" && return 0
        read -r id < "${dir}/dev" 2>/dev/null || return 0
        awk -v id="${id}" '$3 == id { f = 1 } END { exit !f }' /proc/self/mountinfo && return 0
        node=/dev/${dir##*/}
        grep -q "^${node}[[:space:]]" /proc/swaps /proc/mounts 2>/dev/null && return 0
        found=$(timeout -k 1 2 find /proc/[0-9]*/fd -lname "${node}" -print -quit 2>/dev/null) || rc=$?
        [ "${rc}" -lt 124 ] && [ -z "${found}" ] || return 0
    done
    return 1
}

mp_delete_path() {
    _mp_has_holders "$1" && return 1
    multipathd del path "/dev/$1" >/dev/null 2>&1 || true
    echo "1" 2>/dev/null > "/sys/block/$1/device/delete"
}

# Take a non-blocking per-WWID lock on fd 9. Held until the process exits.
# Children must not keep it open.
mp_try_lock() {
    local dir=/run/cs-multipath
    mkdir -p "${dir}" || return 1
    exec 9>"${dir}/$1.lock" || return 1
    flock -n 9
}

mp_unlock() {
    exec 9>&-
}

mp_ensure_wwid_mapper() {
    local map_wwid resolved dest
    map_wwid=$(mp_normalize_map_wwid "$1") || return 1
    dest="/dev/mapper/${map_wwid}"
    if [ "$(mp_prop 'multimap.ensure.wwid.mapper.symlink' 'true')" != "true" ]; then
        return 0
    fi
    resolved=$(mp_resolve_block "${map_wwid}") || return 1
    if [ -e "${dest}" ] && [ "$(readlink -f "${dest}")" = "${resolved}" ]; then
        return 0
    fi
    ln -sfn "${resolved}" "${dest}"
}

# Remove the overlay symlink for this WWID. Leaves a udev-owned link alone.
mp_drop_wwid_mapper() {
    local dest="/dev/mapper/$1"
    if [ -L "${dest}" ] && [ "$2" != "$1" ]; then
        rm -f "${dest}"
    fi
}

mp_scsi_hosts() {
    local h proc want_iscsi want_fc
    want_iscsi=$(mp_prop 'multimap.rescan.iscsi' 'auto')
    want_fc=$(mp_prop 'multimap.rescan.fc' 'auto')
    for h in /sys/class/scsi_host/host*; do
        [ -d "$h" ] || continue
        proc=$(cat "${h}/proc_name" 2>/dev/null)
        case "${proc}" in
            iscsi*|cxgb*|bnx2i|be2iscsi|qedi)
                if [ "${want_iscsi}" = "auto" ] || [ "${want_iscsi}" = "true" ]; then
                    echo "$h"
                fi
                ;;
            qla*|lpfc*|zfcp*|fnic*|csio*|fcoe*|fc_*)
                if [ "${want_fc}" = "auto" ] || [ "${want_fc}" = "true" ]; then
                    echo "$h"
                fi
                ;;
        esac
    done
}

mp_rescan_iscsi_sessions() {
    local mode
    mode=$(mp_prop 'multimap.rescan.iscsi' 'auto')
    if [ "${mode}" = "false" ]; then
        return 0
    fi
    if [ "${mode}" = "auto" ] && [ ! -d /sys/class/iscsi_host ]; then
        return 0
    fi
    if command -v iscsiadm >/dev/null 2>&1; then
        iscsiadm -m session --rescan 2>/dev/null || true
    fi
}

mp_scan_lun() {
    local lun="$1"
    local scan_arg h
    if [ -z "${lun}" ] || [ "${lun}" = "-" ]; then
        scan_arg="- - -"
    else
        scan_arg="- - ${lun}"
    fi
    mp_rescan_iscsi_sessions
    for h in $(mp_scsi_hosts); do
        echo "${scan_arg}" > "${h}/scan" 2>/dev/null || true
    done
}

mp_ensure_multipathd() {
    if systemctl is-active --quiet multipathd; then
        return 0
    fi
    if [ "$(mp_prop 'multimap.multipathd.restart.if.dead' 'true')" != "true" ]; then
        echo "$(date): multipathd is not running"
        return 1
    fi
    systemctl start multipathd
}

mp_reconfigure() {
    if [ "$(mp_prop 'multimap.reconfigure.after.scan' 'true')" = "true" ]; then
        multipathd reconfigure 2>/dev/null || true
    fi
    multipath -v2 2>/dev/null || true
}
