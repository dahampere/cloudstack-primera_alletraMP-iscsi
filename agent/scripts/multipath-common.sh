#!/usr/bin/env bash
# Shared helpers for CloudStack multipath connect/disconnect.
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

# Normalise a WWN/WWID from the array or sysfs to the Linux mpath id (NAA with leading 3).
mp_normalize_map_wwid() {
    local w
    w=$(echo "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/^0x//' -e 's/[^0-9a-f]//g')
    if [ ${#w} -eq 32 ]; then
        echo "3${w}"
    else
        echo "${w}"
    fi
}

mp_bare_wwid() {
    local w
    w=$(mp_normalize_map_wwid "$1")
    if [ "${w#3}" != "$w" ] && [ ${#w} -eq 33 ]; then
        echo "${w#3}"
    else
        echo "${w}"
    fi
}

# First existing block device for this WWID. Alias names (mpathd, …) are discovered, not assumed.
mp_resolve_block() {
    local map_wwid bare p alias
    map_wwid=$(mp_normalize_map_wwid "$1")
    bare=$(mp_bare_wwid "$1")
    for p in \
        "/dev/mapper/${map_wwid}" \
        "/dev/disk/by-id/dm-uuid-mpath-${map_wwid}" \
        "/dev/disk/by-id/scsi-${map_wwid}" \
        "/dev/disk/by-id/wwn-0x${bare}" \
        "/dev/disk/by-id/wwn-0x${map_wwid}"
    do
        if [ -e "$p" ]; then
            readlink -f "$p" 2>/dev/null && return 0
        fi
    done
    alias=$(multipath -l "${map_wwid}" 2>/dev/null | awk 'NR==1 {print $1}')
    if [ -n "${alias}" ] && [ -e "/dev/mapper/${alias}" ]; then
        readlink -f "/dev/mapper/${alias}" 2>/dev/null && return 0
    fi
    return 1
}

mp_ensure_wwid_mapper() {
    local map_wwid resolved dest
    map_wwid=$(mp_normalize_map_wwid "$1")
    dest="/dev/mapper/${map_wwid}"
    if [ -e "$dest" ]; then
        return 0
    fi
    if [ "$(mp_prop 'multimap.ensure.wwid.mapper.symlink' 'true')" != "true" ]; then
        return 0
    fi
    resolved=$(mp_resolve_block "${map_wwid}") || return 1
    ln -sfn "${resolved}" "${dest}"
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
