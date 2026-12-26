#!/usr/bin/env bash
# Install AlletraMP JAR on this CloudStack management node. Does not restart the service.
set -euo pipefail
if [[ $(id -u) -ne 0 ]]; then
    echo "run as root" >&2
    exit 1
fi
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ACS_REF="${ACS_REF:-4.22.2.0}"
JAR="${1:-}"
if [[ -z "$JAR" ]]; then
    JAR="$ROOT/dist/cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar"
fi
if [[ ! -f "$JAR" ]]; then
    echo "missing $JAR" >&2
    echo "usage: $0 /path/to/cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar" >&2
    exit 1
fi
LIB=/usr/share/cloudstack-management/lib
if [[ ! -d "$LIB" ]]; then
    echo "not a CloudStack management node ($LIB missing)" >&2
    exit 1
fi
# Do not touch the fat cloudstack-*.jar
KEEP=$(basename "$JAR")
shopt -s nullglob
for old in "$LIB"/cloud-plugin-storage-volume-alletra-mp-*.jar; do
    base=$(basename "$old")
    [[ "$base" == "$KEEP" ]] && continue
    bakdir=/var/backups/cloudstack-plugin-storage-volume-alletra-mp
    mkdir -p "$bakdir"
    mv "$old" "$bakdir/${base}.superseded.$(date +%Y%m%d%H%M%S)"
    echo "moved superseded $old out of $LIB"
done
install -m 0644 -o root -g root "$JAR" "$LIB/$KEEP"
echo "installed $LIB/$KEEP"
echo "next: systemctl restart cloudstack-management  (one node at a time)"
echo "then: listStorageProviders type=primary  must include AlletraMP and Primera"
