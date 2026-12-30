#!/usr/bin/env bash
# Offline tests for the KVM overlay scripts. Copies them into a temp dir with
# fake /sys and /dev trees and mocked host commands. No root needed.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/../agent/scripts"
export T
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

FAILS=0
check() { # desc expected actual
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected [$2] got [$3]"
        FAILS=$((FAILS + 1))
    fi
}

mkdir -p "$T/bin" "$T/scripts" "$T/etc"
for f in multipath-common connectVolume disconnectVolume cleanStaleMaps; do
    sed -e "s#/sys/#$T/sys/#g" -e "s#/dev/\(sd\|dm\|mapper\|\${\|disk\)#$T/dev/\1#g" \
        -e "s#/lib/udev/scsi_id#$T/bin/scsi_id#" -e "s#/run/cs-multipath#$T/run#" \
        -e "s#/proc/#$T/proc/#g" \
        -e "s#/etc/cloudstack/agent/#$T/etc/#g" "$SRC/$f.sh" > "$T/scripts/$f.sh"
    chmod +x "$T/scripts/$f.sh"
done

# disconnectVolume.sh declines the next N removals queued in $T/decline,
# applying the queued action first.
mv "$T/scripts/disconnectVolume.sh" "$T/scripts/real-disconnect.sh"
cat > "$T/scripts/disconnectVolume.sh" <<'EOF'
#!/bin/bash
if [ -s "$T/decline" ]; then
    read -r action w < "$T/decline"
    sed -i 1d "$T/decline"
    case "$action" in
        recover) echo 4 > "$T/maps/$w.paths"; echo "$w" | tee "$T/ids/sd1" > "$T/ids/sd9" ;;
        hold) echo 1 > "$T/maps/$w.open" ;;
        skip) ;;
    esac
    exit 3
fi
exec "$(dirname "$0")/real-disconnect.sh" "$@"
EOF
chmod +x "$T/scripts/disconnectVolume.sh"

mock() { cat > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
mock logger <<'EOF'
#!/bin/bash
echo "$*" >> "$T/log"
EOF
mock systemctl <<'EOF'
#!/bin/bash
exit 0
EOF
mock sleep <<'EOF'
#!/bin/bash
echo "$1" >> "$T/sleeps"
if [ "$1" = 1 ] && [ -e "$T/release" ]; then
    echo 0 > "$T/maps/$(cat "$T/release").open"
    rm "$T/release"
fi
if [ "$1" = 1 ] && [ -e "$T/recover" ]; then
    echo 4 > "$T/maps/$(cat "$T/recover").paths"
    rm "$T/recover"
fi
exit 0
EOF
mock pgrep <<'EOF'
#!/bin/bash
echo "${MOCK_OTHER_PID:-$PPID}"
EOF
mock scsi_id <<'EOF'
#!/bin/bash
d=${@: -1}; d=${d##*/}
[ -e "$T/probebroken" ] && exit 1
[ -s "$T/ids/$d" ] || exit 1
cat "$T/ids/$d"
EOF
mock dmsetup <<'EOF'
#!/bin/bash
w=${@: -1}; w=${w#mpath-}
[ -e "$T/maps/$w.open" ] || exit 1
echo "  $(cat "$T/maps/$w.open")"
EOF
mock multipath <<'EOF'
#!/bin/bash
echo "multipath $*" >> "$T/calls"
if [ "$1" = -v2 ]; then
    [ -e "$T/vanish" ] && rm -rf "$T"/sys/block/dm-* "$T"/dev/dm-*
    blocked=0
    [ -e "$T/blocker" ] && ! grep -q 1 "$T/sys/block/$(cat "$T/blocker")/device/delete" && blocked=1
    if [ -d "$T/pending/dm-9" ] && [ "$blocked" = 0 ]; then
        mv "$T/pending/dm-9" "$T/sys/block/"
        : > "$T/dev/dm-9"
        echo 0 > "$T/maps/$(sed 's/^mpath-//' "$T/sys/block/dm-9/dm/uuid").open"
        mv "$T/pending/"*.paths "$T/maps/"
    fi
fi
[ "$1" = -f ] || exit 0
[ -e "$T/flushfail" ] && exit 1
for d in "$T"/sys/block/dm-*; do
    [ -d "$d" ] && [ "$(cat "$d/dm/name")" = "$2" ] || continue
    w=$(cat "$d/dm/uuid"); w=${w#mpath-}
    [ "$(cat "$T/maps/$w.open")" = "$(ls "$d/holders" | wc -l)" ] || exit 1
    for h in "$d"/holders/*; do
        [ -e "$h" ] || continue
        hw=$(cat "$T/sys/block/${h##*/}/dm/uuid")
        [ "$(cat "$T/maps/$hw.open")" = 0 ] || exit 1
    done
    for h in "$d"/holders/*; do [ -e "$h" ] && rm -rf "$T/sys/block/${h##*/}"; done
    echo "$w" >> "$T/flushed"
    rm -rf "$d" "$T/dev/${d##*/}"
    exit 0
done
exit 1
EOF
mock multipathd <<'EOF'
#!/bin/bash
echo "multipathd $*" >> "$T/calls"
[ "$1" = list ] || exit 0
[ "$#" = 5 ] && [ "$5" = "%w %N %n %Q" ] || { echo "bad args" >&2; exit 1; }
[ -e "$T/down" ] && exit 1
for d in "$T"/sys/block/dm-*; do
    [ -d "$d" ] || continue
    w=$(cat "$d/dm/uuid"); w=${w#mpath-}
    echo "$w $(cat "$T/maps/$w.paths") $(cat "$d/dm/name") $(cat "$T/maps/$w.q")"
done
exit 0
EOF
export PATH="$T/bin:$PATH"
export MULTIMAP_RESCAN_ISCSI=false MULTIMAP_RESCAN_FC=false

reset_host() {
    rm -rf "$T/sys" "$T/dev" "$T/maps" "$T/pending" "$T/vanish" "$T/flushfail" "$T/recover" "$T/down" \
        "$T/ids" "$T/proc" "$T/release" "$T/blocker" "$T/probebroken" "$T/decline"
    mkdir -p "$T/sys/block" "$T/dev/mapper" "$T/maps" "$T/pending" "$T/ids" "$T/proc/self" "$T/proc/100/fd"
    : > "$T/proc/self/mountinfo"; : > "$T/proc/swaps"; : > "$T/proc/mounts"
    : > "$T/log"; : > "$T/sleeps"; : > "$T/calls"; : > "$T/flushed"
    N=0
}

wwid_for() { printf '360002ac000000000%08x0000abcd' "$1"; }

H=0
add_path() { # sd wwid lun [dead]
    H=$((H + 1))
    local t="$T/sys/devices/$H:0:0:$3"
    mkdir -p "$t" "$T/sys/block/$1/holders"
    ln -s "$t" "$T/sys/block/$1/device"
    echo "8:$H" > "$T/sys/block/$1/dev"
    echo "naa.${2#3}" > "$t/wwid"
    : > "$t/delete"; : > "$t/rescan"
    [ -n "${4:-}" ] || echo "$2" > "$T/ids/$1"
}

add_part() { # parent-dm part-dm uuid [open]
    mkdir -p "$T/sys/block/$1/holders/$2" "$T/sys/block/$2/dm" "$T/sys/block/$2/holders"
    echo "$3" > "$T/sys/block/$2/dm/uuid"
    echo "${2}p" > "$T/sys/block/$2/dm/name"
    echo "${4:-0}" > "$T/maps/$3.open"
}

add_map() { # alias wwid paths queueing [open] [lun]
    local dm="dm-$N" s
    N=$((N + 1))
    mkdir -p "$T/sys/block/$dm/dm" "$T/sys/block/$dm/slaves" "$T/sys/block/$dm/holders"
    echo "mpath-$2" > "$T/sys/block/$dm/dm/uuid"
    echo "$1" > "$T/sys/block/$dm/dm/name"
    : > "$T/dev/$dm"
    ln -s "$T/dev/$dm" "$T/dev/mapper/$2"
    s="sd$N"
    mkdir -p "$T/sys/block/$dm/slaves/$s"
    add_path "$s" "$2" "${6:-1}" "$([ "$3" = 0 ] && echo dead)"
    echo "$3" > "$T/maps/$2.paths"
    echo "$4" > "$T/maps/$2.q"
    echo "${5:-0}" > "$T/maps/$2.open"
}

# Load captured `multipathd list maps status` output; queueing may contain a space.
load_fixture() {
    local alias paths q i=0
    reset_host
    while read -r alias paths q; do
        i=$((i + 1))
        add_map "$alias" "$(wwid_for "$i")" "$paths" "$q"
        echo "$alias" > "$T/maps/$(wwid_for "$i").alias"
    done < <(awk 'NR > 1 { q = $3; for (k = 4; k < NF - 2; k++) q = q " " $k; print $1, $(NF-2), q }' "$1")
}

deleted() { grep -l 1 "$T"/sys/block/sd*/device/delete 2>/dev/null | wc -l; }
flushed_aliases() { while read -r w; do cat "$T/maps/$w.alias"; done < "$T/flushed" | sort | xargs; }
run() { OUT=$("$T/scripts/$1.sh" "${@:2}" 2>&1); RC=$?; }

# shellcheck disable=SC1091
. "$T/scripts/multipath-common.sh"

W=$(wwid_for 1); B=${W#3}; W2=$(wwid_for 2)

# --- normalisation
check "normalise bare WWN" "$W" "$(mp_normalize_map_wwid "$B")"
check "normalise WWID" "$W" "$(mp_normalize_map_wwid "$W")"
check "normalise upper case" "$W" "$(mp_normalize_map_wwid "${B^^}")"
check "normalise 0x prefix" "$W" "$(mp_normalize_map_wwid "0x$B")"
for bad in ab aba pathba mpathba mpathbi "${B}g" "4$B" "g${B#?}" "/dev/mapper/$W"; do
    mp_normalize_map_wwid "$bad" >/dev/null
    check "reject $bad" 1 $?
done

# --- selection from captured host output
echo "multimap.cleanup.timeout.secs=60" > "$T/etc/agent.properties"
load_fixture "$HERE/fixtures/host-a.status"
run cleanStaleMaps
check "host A: every zero-path map flushed by WWID" \
    "mpathae mpathah mpathar mpathas mpathat mpathau mpathav mpathba mpathbb mpathbc mpathbd mpathbe mpathbf mpathbn" \
    "$(flushed_aliases)"
check "host A: healthy maps kept" 14 "$(ls -d "$T"/sys/block/dm-* | wc -l)"
check "cleanup does not sleep" "" "$(cat "$T/sleeps")"
load_fixture "$HERE/fixtures/host-b.status"
run cleanStaleMaps
check "host B: every zero-path map flushed by WWID" "mpathaa mpathbi" "$(flushed_aliases)"

check "other vendors, recovering maps and junk are ignored" "$W" "$(printf '%s\n' \
    '3624a937000000000000000010000abcd 0 mpathx off' "$W2 0 mpathy 12 sec" 'mpathba 0 mpathba off' \
    'fail' "$W 0 mpathz off" | mp_stale_candidates)"

# --- in-use maps (e.g. a running guest during backup)
reset_host
add_map mpathba "$W" 0 off 1
add_map mpathbb "$W2" 0 off 0
mkdir "$T/sys/block/dm-1/holders/dm-9"
run cleanStaleMaps
check "held and stacked maps kept" "0" "$(deleted)"
check "held map symlink kept" yes "$([ -L "$T/dev/mapper/$W" ] && echo yes)"
check "flushes not attempted" 0 "$(grep -c 'multipath -f' "$T/calls")"
run disconnectVolume "$W" --stale-cleanup
check "cleanup recheck keeps held map" 0 "$(grep -c 'multipath -f' "$T/calls")"

reset_host
add_map mpathba "$W" 0 off
rm "$T/maps/$W.open"
run cleanStaleMaps
check "unknown open count keeps map" 0 "$(grep -c 'multipath -f' "$T/calls")"
MOCK_OTHER_PID=1 run cleanStaleMaps
check "single instance guard" 1 "$(grep -c 'already running' <<< "$OUT")"
touch "$T/down"; run cleanStaleMaps; rm "$T/down"
check "multipathd unavailable is tolerated" 0 "$RC"

# --- disconnect
reset_host
add_map mpathba "$W" 4 "5 chk"
run disconnectVolume pathba
check "invalid disconnect exits 1" 1 "$RC"
check "invalid disconnect touches nothing" "" "$(cat "$T/calls")"
run disconnectVolume "$B"
check "ACS detach succeeds" 0 "$RC"
check "ACS detach flushes by alias" "multipath -f mpathba" "$(grep 'multipath -f' "$T/calls")"
check "ACS detach removes path" 1 "$(deleted)"
check "ACS detach removes symlink" no "$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"
check "ACS detach keeps settle delay" 10 "$(cat "$T/sleeps")"

: > "$T/calls"; : > "$T/sleeps"
run disconnectVolume "$B"
check "missing map is idempotent" 0 "$RC"
check "missing map touches nothing" ":" ":$(cat "$T/calls" "$T/sleeps")"

reset_host
add_map mpathba "$W" 4 "5 chk"
add_map mpathbb "$W2" 4 "5 chk"
ln -sfn "$T/dev/dm-0" "$T/dev/mapper/$W2"
run disconnectVolume "$W2"
check "stale symlink cannot redirect detach" "$W2" "$(cat "$T/flushed")"

reset_host
add_map mpathba "$W" 4 "5 chk" 1
run disconnectVolume "$B"
check "ACS detach attempts flush" 5 "$(grep -c 'multipath -f mpathba' "$T/calls")"
check "busy map keeps paths" 0 "$(deleted)"
check "busy map keeps symlink" yes "$([ -L "$T/dev/mapper/$W" ] && echo yes)"

# --- connect
reset_host
add_map mpathba "$W" 0 off 1
rm "$T/dev/mapper/$W"
run connectVolume 1 "$B"
check "connect succeeds on held map" 0 "$RC"
check "connect does not try to flush held map" 0 "$(grep -c 'multipath -f' "$T/calls")"
check "connect rescans slaves" 1 "$(cat "$T/sys/block/sd1/device/rescan")"
check "connect keeps failed paths" 0 "$(deleted)"
check "connect creates symlink" "$T/dev/dm-0" "$(readlink "$T/dev/mapper/$W")"
check "connect warns about no paths" 1 "$(grep -c 'no active paths' "$T/log")"
run connectVolume 1 mpathba
check "invalid connect exits 1" 1 "$RC"

# Stage dm-9 for $W, which appears on the next `multipath -v2`.
stage_discovery() { # active paths [lun]
    mkdir -p "$T/pending/dm-9/dm" "$T/pending/dm-9/slaves/sd9" "$T/pending/dm-9/holders"
    add_path sd9 "$W" "${2:-7}" "$([ "$1" = 0 ] && echo dead)"
    echo "mpath-$W" > "$T/pending/dm-9/dm/uuid"
    echo mpathbb > "$T/pending/dm-9/dm/name"
    echo "$1" > "$T/pending/$W.paths"
    echo "5 chk" > "$T/maps/$W.q"
    [ -e "$T/maps/$W.open" ] || echo 0 > "$T/maps/$W.open"
}
# The mock sleep returns at once, so stop after one discovery round.
export MULTIMAP_DISK_WAIT_SECS=0
run_err() { ERR=$("$T/scripts/$1.sh" "${@:2}" 2>&1 >/dev/null); RC=$?; }
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

reset_host
add_map mpathba "$W" 4 "5 chk"
check "active path count" 4 "$(mp_active_paths "$B")"
mp_active_paths "$W2"
check "active path count of unknown map" 1 $?
echo junk > "$T/maps/$W.paths"
mp_active_paths "$W"
check "non-numeric path count" 1 $?

reset_host
add_map mpathba "$W" 4 "5 chk"
run connectVolume 1 "$B"
check "connect reuses healthy map" "0:" "$RC:$(cat "$T/flushed")"
check "healthy map needs no extra wait" 2 "$(cat "$T/sleeps")"
run disconnectVolume "$W" --stale-connect
check "stale-connect keeps healthy map" "" "$(cat "$T/flushed")"

for q in off "12 sec"; do
    reset_host
    add_map mpathba "$W" 0 "$q"
    stage_discovery 4
    run connectVolume 7 "$B"
    check "stale map ($q) replaced" "0:$W" "$RC:$(cat "$T/flushed")"
    check "stale map ($q) old path removed" 1 "$(cat "$T/sys/block/sd1/device/delete")"
    check "stale map ($q) rediscovered" "$T/dev/dm-9" "$(readlink "$T/dev/mapper/$W")"
    check "stale map ($q) skips settle delay" 2 "$(cat "$T/sleeps")"
done

reset_host
add_map mpathba "$W" 0 off
touch "$T/flushfail"
run_err connectVolume 7 "$B"
check "failed stale removal exits 1" 1 "$RC"
check "failed stale removal on stderr" yes "$(has "$ERR" "could not be removed")"
check "failed stale removal keeps paths" 0 "$(deleted)"

reset_host
stage_discovery 0
run_err connectVolume 7 "$B"
check "discovered map without active path exits 1" 1 "$RC"
check "no active path on stderr" yes "$(has "$ERR" "no path became active")"
check "waits for an active path" 5 "$(grep -c '^1$' "$T/sleeps")"

reset_host
stage_discovery 0
echo "$W" > "$T/recover"
run connectVolume 7 "$B"
check "late active path is accepted" 0 "$RC"

reset_host
add_map mpathba "$W" 0 off
touch "$T/down"
run connectVolume 7 "$B"
check "unknown count keeps map and succeeds" "0:" "$RC:$(cat "$T/flushed")"
check "unknown count is logged" 1 "$(grep -c 'count unavailable' "$T/log")"
run disconnectVolume "$W" --stale-connect
check "stale-connect keeps map with unknown count" "" "$(cat "$T/flushed")"

reset_host
add_map mpathba "$W" 0 off 1
run disconnectVolume "$W" --stale-connect
check "stale-connect keeps held map" 0 "$(grep -c 'multipath -f' "$T/calls")"

reset_host
add_map mpathba "$W" 4 "5 chk"
touch "$T/vanish"
run_err connectVolume 7 "$B"
check "vanished map exits 1" 1 "$RC"
check "vanished map on stderr" yes "$(has "$ERR" "disappeared")"
# --- kpartx partitions
with_parts() { # parent open, second partition open
    reset_host
    add_map mpathba "$W" 0 off "$1"
    add_part dm-0 dm-20 "part1-mpath-$W"
    add_part dm-0 dm-21 "part2-mpath-$W" "${2:-0}"
}
with_parts 2; run cleanStaleMaps
check "idle partitions do not block cleanup" "$W" "$(cat "$T/flushed")"
with_parts 2 1; run cleanStaleMaps
check "open partition keeps map" "" "$(cat "$T/flushed")"
with_parts 3; run cleanStaleMaps
check "extra parent open keeps map" "" "$(cat "$T/flushed")"
with_parts 2; mkdir "$T/sys/block/dm-21/holders/dm-30"; run cleanStaleMaps
check "LVM on a partition keeps map" "" "$(cat "$T/flushed")"
reset_host; add_map mpathba "$W" 0 off 1; add_part dm-0 dm-20 LVM-abc; run cleanStaleMaps
check "LVM on the map keeps it" "" "$(cat "$T/flushed")"
reset_host; add_map mpathba "$W" 0 off 1; add_part dm-0 dm-20 "part1-mpath-$W2"; run cleanStaleMaps
check "foreign partition uuid keeps map" "" "$(cat "$T/flushed")"

# --- live probe
W3=$(wwid_for 3); X=3624a937000000000000000010000abcd
reset_host
add_map mpathae "$W" 4 "5 chk" 1 25
add_part dm-0 dm-20 "part1-mpath-$W"
: > "$T/ids/sd1"
add_map mpathc "$W3" 4 "5 chk" 1 9
stage_discovery 4 2
run connectVolume 2 "$B"
check "stale count on old LUN is replaced" "0:$W" "$RC:$(cat "$T/flushed")"
check "replacement found on new LUN" "$T/dev/dm-9" "$(readlink "$T/dev/mapper/$W")"

reset_host
add_map mpathba "$W" 4 "5 chk" 0 25
run connectVolume 2 "$B"
check "healthy map on another LUN kept" "0:" "$RC:$(cat "$T/flushed")"
check "LUN mismatch logged" yes "$(has "$(cat "$T/log")" "another LUN")"

reset_host
add_map mpathba "$W" 4 "5 chk"
echo "$W2" > "$T/ids/sd1"
stage_discovery 4 1
run connectVolume 1 "$B"
check "path answering as another volume is replaced" "0:$W" "$RC:$(cat "$T/flushed")"

reset_host
add_map mpathba "$W" 4 "5 chk"
add_map mpathc "$W3" 4 "5 chk" 1 9
touch "$T/probebroken"
run connectVolume 1 "$B"
check "broken probe does not replace maps" "0:" "$RC:$(cat "$T/flushed")"

reset_host
add_map mpathba "$W" 4 "5 chk" 1
: > "$T/ids/sd1"
run connectVolume 1 "$B"
check "held map failing probe kept" "0:" "$RC:$(cat "$T/flushed")"

reset_host
add_map mpathx "$X" 0 off
run_err connectVolume 1 "$X"
check "other vendor is not auto-removed" "1::" "$RC:$(cat "$T/flushed"):$([ -L "$T/dev/mapper/$X" ] || echo gone)"

# --- freeing the target LUN
blocker() { # other-wwid cached-paths open
    reset_host
    add_map mpathbb "$1" "$2" off "$3" 2
    add_map mpathc "$W3" 4 "5 chk" 1 9
    echo sd1 > "$T/blocker"
    stage_discovery 4 2
}
blocker "$W2" 0 0; run connectVolume 2 "$B"
check "other volume's dead map cleared" "0:$W2" "$RC:$(cat "$T/flushed")"
blocker "$W2" 4 0; : > "$T/ids/sd1"; run connectVolume 2 "$B"
check "other volume's dead map with stale count cleared" "0:$W2" "$RC:$(cat "$T/flushed")"
blocker "$W2" 4 0; run connectVolume 2 "$B"
check "other volume's live map kept" "1:" "$RC:$(cat "$T/flushed")"
blocker "$W2" 0 1; run connectVolume 2 "$B"
check "other volume's held map kept" "1:" "$RC:$(cat "$T/flushed")"
blocker "$X" 0 0; run connectVolume 2 "$B"
check "other vendor's map kept" "1:" "$RC:$(cat "$T/flushed")"
blocker "$W2" 0 0; echo 0 > "$T/maps/$W3.paths"; run connectVolume 2 "$B"
check "nothing cleared when no map is active" "1:" "$RC:$(cat "$T/flushed")"

orphan() { # wwid [dead]
    reset_host
    add_path sd50 "$1" 2 "${2:-}"
    add_map mpathc "$W3" 4 "5 chk" 1 9
    echo sd50 > "$T/blocker"
    stage_discovery 4 2
}
orphan "$W2" dead; run connectVolume 2 "$B"
check "dead orphan path cleared" "0:1" "$RC:$(deleted)"
orphan "$W2"; run connectVolume 2 "$B"
check "live orphan path kept" "1:0" "$RC:$(deleted)"
orphan "$X" dead; run connectVolume 2 "$B"
check "other vendor's orphan kept" "1:0" "$RC:$(deleted)"
orphan "$W2" dead
echo "1 2 $(cat "$T/sys/block/sd50/dev") / /mnt" > "$T/proc/self/mountinfo"
run connectVolume 2 "$B"
check "mounted orphan kept" "1:0" "$RC:$(deleted)"
orphan "$W2" dead; ln -s "$T/dev/sd50" "$T/proc/100/fd/3"; run connectVolume 2 "$B"
check "open orphan kept" "1:0" "$RC:$(deleted)"
orphan "$W2" dead; mkdir "$T/sys/block/sd50/holders/md0"; run connectVolume 2 "$B"
check "stacked orphan kept" "1:0" "$RC:$(deleted)"

# --- failure handling
reset_host
stage_discovery 0
run connectVolume 7 "$B"
check "failed connect removes dead map" "1:$W" "$RC:$(cat "$T/flushed")"
check "failed connect leaves no link" no "$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"
reset_host
add_map mpathba "$W" 0 off
touch "$T/flushfail"
run connectVolume 7 "$B"
check "unremovable dead map loses its link" "1:no" "$RC:$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"
check "removal tried once per attempt" 3 "$(grep -c 'multipath -f' "$T/calls")"

reset_host
add_map mpathba "$W" 0 off 1
echo "$W" > "$T/release"
stage_discovery 4
run connectVolume 7 "$B"
check "brief busy reading does not hide stale map" "0:$W" "$RC:$(cat "$T/flushed")"

reset_host
add_map mpathba "$W" 0 off
mkdir -p "$T/run"
exec 8>"$T/run/$W.lock"; flock 8
run disconnectVolume "$W" --stale-cleanup
check "cleanup skips locked map" "0:" "$RC:$(cat "$T/flushed")"
run disconnectVolume "$W" --stale-connect
check "stale-connect fails on locked map" "1:" "$RC:$(cat "$T/flushed")"
exec 8>&-
run disconnectVolume "$W" --stale-connect
check "removal works after unlock" "0:$W" "$RC:$(cat "$T/flushed")"

# --- control maps
two_stale() { # control open count
    reset_host
    add_map mpathbn "$W2" 4 "5 chk" 0 25
    add_map mpathae "$W" 4 "5 chk" 0 26
    : > "$T/ids/sd1"; : > "$T/ids/sd2"
    add_map mpathc "$W3" 4 "5 chk" "$1" 9
    stage_discovery 4 2
}
two_stale 1; run connectVolume 2 "$B"
check "stale sibling does not hide stale map" "0:$W" "$RC:$(cat "$T/flushed")"
two_stale 0; run connectVolume 2 "$B"
check "later idle control map is tried" "0:$W" "$RC:$(cat "$T/flushed")"
reset_host
for i in 4 5 6; do add_map "mpathd$i" "$(wwid_for $i)" 4 "5 chk"; : > "$T/ids/sd$N"; done
add_map mpathc "$W3" 4 "5 chk" 1 9
mp_probe_trusted "$W"
check "held maps are preferred as controls" 0 $?
touch "$T/probebroken"; mp_probe_trusted "$W"
check "probe distrusted when no map answers" 1 $?
reset_host; mp_probe_trusted "$W"
check "probe trusted with no control map" 0 $?
orphan "$W2" dead
add_map mpathz "$(wwid_for 4)" 4 "5 chk" 0 8
: > "$T/ids/sd1"; run connectVolume 2 "$B"
check "orphan cleared when first control is silent" "0:1" "$RC:$(deleted)"
orphan "$W2" dead; touch "$T/probebroken"; run connectVolume 2 "$B"
check "orphan kept when probe is distrusted" "1:0" "$RC:$(deleted)"

# --- declined re-check
reset_host
add_map mpathba "$W" 0 off 1
run disconnectVolume "$W" --stale-connect
check "kept map exits 3" 3 "$RC"
declined() { reset_host; add_map mpathba "$W" 0 off; printf '%s\n' "$@" > "$T/decline"; }
declined "recover $W"; run connectVolume 1 "$B"
check "map recovered after decline is reused" "0:" "$RC:$(cat "$T/flushed")"
declined "hold $W"; run connectVolume 1 "$B"
check "map held after decline is kept" "0::" "$RC:$(cat "$T/flushed"):$([ -L "$T/dev/mapper/$W" ] || echo gone)"
declined "skip $W"; stage_discovery 4 1; run connectVolume 1 "$B"
check "declined removal is retried" "0:$W" "$RC:$(cat "$T/flushed")"
declined "skip $W" "skip $W"; run_err connectVolume 1 "$B"
check "twice declined removal fails" "1:no" "$RC:$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"

reset_host; stage_discovery 0; echo "recover $W" > "$T/decline"; run connectVolume 7 "$B"
check "map recovered during failure keeps link" "1:yes" "$RC:$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"
reset_host; stage_discovery 0; echo "skip $W" > "$T/decline"; run connectVolume 7 "$B"
check "still stale map after decline loses link" "1:no" "$RC:$([ -L "$T/dev/mapper/$W" ] && echo yes || echo no)"
reset_host; add_map mpathba "$W" 0 off 1; echo "$W" > "$T/release"; touch "$T/flushfail"
run connectVolume 1 "$B"
check "busy then idle dead map is not accepted" 1 "$RC"

check "no iSCSI logout" 0 "$(grep -v '^ *#' "$SRC"/*.sh | grep -c -- '--logout')"

[ "$FAILS" = 0 ] && echo "all passed" || { echo "$FAILS failed"; exit 1; }
