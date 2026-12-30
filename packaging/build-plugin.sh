#!/usr/bin/env bash
# Build cloud-plugin-storage-volume-alletra-mp against Apache CloudStack.
# Does not modify a running cluster.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ACS_REF="${ACS_REF:-4.22.2.0}"
ACS_DIR="${ACS_DIR:-$ROOT/../cloudstack}"
if [[ -z "${JAVA_HOME:-}" || ! -x "${JAVA_HOME}/bin/java" ]]; then
    if [[ -x /usr/lib/jvm/java-11-openjdk-amd64/bin/java ]]; then
        JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
    fi
fi
if [[ -n "${JAVA_HOME:-}" ]]; then
    export JAVA_HOME
    export PATH="$JAVA_HOME/bin:${PATH:-/usr/bin}"
fi

if [[ ! -f "$ROOT/plugin/alletra-mp/pom.xml" ]]; then
    echo "missing $ROOT/plugin/alletra-mp" >&2
    exit 1
fi

if [[ ! -f "$ACS_DIR/plugins/pom.xml" ]]; then
    echo "ACS tree not found at $ACS_DIR" >&2
    echo "Clone: git clone --branch $ACS_REF --depth 1 https://github.com/apache/cloudstack.git $ACS_DIR" >&2
    exit 1
fi

rm -rf "$ACS_DIR/plugins/storage/volume/alletra-mp"
cp -a "$ROOT/plugin/alletra-mp" "$ACS_DIR/plugins/storage/volume/alletra-mp"
python3 "$ROOT/packaging/insert-acs-module.py" "$ACS_DIR/plugins/pom.xml"

(
    cd "$ACS_DIR"
    # install so a later `mvn -pl ... test` can resolve ACS 4.22.2.0 from the local repo
    mvn -pl plugins/storage/volume/alletra-mp -am install -DskipTests
)

mkdir -p "$ROOT/dist"
cp -a "$ACS_DIR/plugins/storage/volume/alletra-mp/target/cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar" \
    "$ROOT/dist/"
ls -l "$ROOT/dist/cloud-plugin-storage-volume-alletra-mp-${ACS_REF}.jar"
