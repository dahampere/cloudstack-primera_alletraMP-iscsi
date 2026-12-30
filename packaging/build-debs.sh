#!/usr/bin/env bash
# Build two Debian packages from dist/ JAR + agent/scripts.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VER=$(tr -d ' \n' < "$ROOT/VERSION")
# Bump for script-only fixes so apt upgrades hosts that already have $VER.
KVM_VER="${VER}-1"
ACS_REF="${ACS_REF:-4.22.2.0}"
JAR="$ROOT/dist/cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar"
if [[ ! -f "$JAR" ]]; then
    echo "missing $JAR — run packaging/build-plugin.sh first" >&2
    exit 1
fi

STAGE="$ROOT/dist/stage"
rm -rf "$STAGE"
mkdir -p "$ROOT/dist"

_dpkg_deb() {
    local tree=$1 out=$2
    if command -v fakeroot >/dev/null 2>&1; then
        fakeroot dpkg-deb --build "$tree" "$out"
    elif dpkg-deb --help 2>&1 | grep -q root-owner-is-group; then
        dpkg-deb --root-owner-is-group --build "$tree" "$out"
    else
        dpkg-deb --build "$tree" "$out"
    fi
}

# --- management plugin ---
MS="$STAGE/ms"
mkdir -p "$MS/usr/share/cloudstack-management/lib" "$MS/DEBIAN"
cp -a "$JAR" "$MS/usr/share/cloudstack-management/lib/"
cat > "$MS/DEBIAN/control" <<EOF
Package: cloudstack-plugin-storage-volume-alletra-mp
Version: $VER
Section: admin
Priority: optional
Architecture: all
Depends: cloudstack-management
Maintainer: ACS Alletra MP plugin authors
Description: CloudStack $ACS_REF primary storage provider AlletraMP
 HPE Alletra Storage MP / Primera WSAPI adapter (not Nimble Alletra 5k/6k).
 Install on every management node, then rolling-restart cloudstack-management.
EOF
cat > "$MS/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
LIB=/usr/share/cloudstack-management/lib
KEEP=cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar
# ACS loads every *.jar in LIB. Drop superseded AlletraMP JARs left by an older
# package revision or a manual copy.
if [ -d "\$LIB" ]; then
    for old in "\$LIB"/cloud-plugin-storage-volume-alletra-mp-*.jar; do
        [ -e "\$old" ] || continue
        base=\$(basename "\$old")
        [ "\$base" = "\$KEEP" ] && continue
        bakdir=/var/backups/cloudstack-plugin-storage-volume-alletra-mp
        mkdir -p "\$bakdir"
        mv "\$old" "\$bakdir/\${base}.superseded.\$(date +%Y%m%d%H%M%S)"
        echo "moved superseded \$old out of \$LIB"
    done
fi
echo "cloudstack-plugin-storage-volume-alletra-mp: rolling-restart cloudstack-management on each node (do not restart all at once)."
exit 0
EOF
chmod 0755 "$MS/DEBIAN/postinst"
_dpkg_deb "$MS" "$ROOT/dist/cloudstack-plugin-storage-volume-alletra-mp_${VER}_all.deb"

# --- KVM host overlay ---
KVM="$STAGE/kvm"
MP_DST=usr/share/cloudstack-common/scripts/storage/multipath
mkdir -p "$KVM/$MP_DST" "$KVM/DEBIAN"
for f in connectVolume.sh disconnectVolume.sh cleanStaleMaps.sh multipath-common.sh; do
    cp -a "$ROOT/agent/scripts/$f" "$KVM/$MP_DST/"
    chmod 0755 "$KVM/$MP_DST/$f"
done
cat > "$KVM/DEBIAN/control" <<EOF
Package: cloudstack-alletra-mp-kvm
Version: $KVM_VER
Section: admin
Priority: optional
Architecture: all
Depends: cloudstack-common, open-iscsi, multipath-tools
Maintainer: ACS Alletra MP plugin authors
Description: KVM iSCSI connect overlay for Alletra Storage MP
 Replaces stock FC-only connectVolume.sh so FiberChannelAdapter paths work
 over existing iSCSI sessions. Restore after cloudstack-common upgrades
 (this package uses dpkg-divert).
EOF
cat > "$KVM/DEBIAN/preinst" <<'EOF'
#!/bin/sh
set -e
MP=/usr/share/cloudstack-common/scripts/storage/multipath
for f in connectVolume.sh disconnectVolume.sh cleanStaleMaps.sh; do
    if [ -e "$MP/$f" ] && [ ! -e "$MP/$f.stock" ]; then
        dpkg-divert --package cloudstack-alletra-mp-kvm --add --rename \
            --divert "$MP/$f.stock" "$MP/$f" || true
    fi
done
exit 0
EOF
cat > "$KVM/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
MP=/usr/share/cloudstack-common/scripts/storage/multipath
if [ "$1" = remove ] || [ "$1" = purge ]; then
    for f in connectVolume.sh disconnectVolume.sh cleanStaleMaps.sh; do
        dpkg-divert --package cloudstack-alletra-mp-kvm --remove --rename "$MP/$f" || true
    done
fi
exit 0
EOF
chmod 0755 "$KVM/DEBIAN/preinst" "$KVM/DEBIAN/postrm"
_dpkg_deb "$KVM" "$ROOT/dist/cloudstack-alletra-mp-kvm_${KVM_VER}_all.deb"

ls -l "$ROOT/dist"/*.deb "$JAR"
