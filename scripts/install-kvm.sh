#!/usr/bin/env bash
# Overlay iSCSI-capable multipath connect scripts on this KVM host.
# Does not restart cloudstack-agent. Does not iscsiadm logout.
set -euo pipefail
if [[ $(id -u) -ne 0 ]]; then
    echo "run as root" >&2
    exit 1
fi
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MP=/usr/share/cloudstack-common/scripts/storage/multipath
if [[ ! -d "$MP" ]]; then
    echo "not a CloudStack KVM host ($MP missing)" >&2
    exit 1
fi
for f in connectVolume.sh disconnectVolume.sh cleanStaleMaps.sh; do
    if [[ -e "$MP/$f" && ! -e "$MP/$f.stock" ]]; then
        dpkg-divert --package cloudstack-alletra-mp-kvm --add --rename \
            --divert "$MP/$f.stock" "$MP/$f" || true
    fi
done
# Common helpers first: the other scripts depend on them.
install -m 0755 -o root -g root "$ROOT/agent/scripts/multipath-common.sh" "$MP/multipath-common.sh"
install -m 0755 -o root -g root "$ROOT/agent/scripts/connectVolume.sh" "$MP/connectVolume.sh"
install -m 0755 -o root -g root "$ROOT/agent/scripts/disconnectVolume.sh" "$MP/disconnectVolume.sh"
install -m 0755 -o root -g root "$ROOT/agent/scripts/cleanStaleMaps.sh" "$MP/cleanStaleMaps.sh"
n=$(grep -c mp_scan_lun "$MP/connectVolume.sh" || true)
c=$(grep -c mp_stale_candidates "$MP/cleanStaleMaps.sh" || true)
echo "installed overlay; mp_scan_lun count=$n, mp_stale_candidates count=$c (expect 1 each)"
echo "do not iscsiadm logout of the Alletra target; sessions must stay logged in"
