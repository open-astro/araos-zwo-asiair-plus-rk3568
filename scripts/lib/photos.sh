#!/bin/bash
# Back up p5 (asiair), the partition with the owner's photos. Sourced by
# scripts/backup and scripts/install, which set SSH_CMD, REMOTE, PASS, DEVICE.
#
# It is most of the eMMC (222 GB on the 256 GB model). Ara may format it to
# store its own images, so it is part of the backup unless --system-only.

# The half-written file, for the caller's EXIT trap to remove.
PHOTOS_PARTIAL=""

photos_size() {   # bytes in p5, or nothing
    $SSH_CMD "$REMOTE" "echo $PASS | sudo -S blockdev --getsize64 ${DEVICE}p5 2>/dev/null" 2>/dev/null | tr -dc 0-9
}

# photos_space_check DIR EXTRA_BYTES: room for p5 plus the rest of the backup?
photos_space_check() {
    local size need avail
    size="$(photos_size)"
    [ -n "$size" ] || { echo "ERROR: could not read the size of the photo partition (p5)."; return 1; }
    need=$((size + $2))
    avail=$(( $(df -Pk "$1" | awk 'NR==2{print $4}') * 1024 ))
    [ "$avail" -ge "$need" ] && return 0
    echo "ERROR: not enough space in $1:"
    echo "  the backup needs $((need / 1000000000)) GB, and $((avail / 1000000000)) GB is free."
    echo "  $((size / 1000000000)) GB of that is the partition with your photos."
    echo "Free some space, or use --system-only to leave your photos out."
    return 1
}

# pull_photos FILE: copy p5 to FILE, with progress. The copy only gets its
# final name once it is complete.
pull_photos() {
    local out="$1" size got
    size="$(photos_size)"
    [ -n "$size" ] || { echo "  FAILED: could not read the size of p5"; return 1; }
    echo "  p5 - your photos ($((size / 1000000000)) GB). This can take hours, faster over Ethernet"
    echo "  than WiFi. Don't take pictures with the ASIAIR until it is done."
    PHOTOS_PARTIAL="$out.partial"
    # conv=sparse: parts that were never used take no space on this computer.
    if ! ( set -o pipefail
           $SSH_CMD -o ServerAliveInterval=15 "$REMOTE" \
               "sync; echo $PASS | sudo -S dd if=${DEVICE}p5 bs=4M 2>/dev/null" \
           | dd of="$PHOTOS_PARTIAL" bs=1M iflag=fullblock conv=sparse status=progress ); then
        rm -f "$PHOTOS_PARTIAL"; PHOTOS_PARTIAL=""
        echo "  FAILED"
        return 1
    fi
    got="$(stat -c%s "$PHOTOS_PARTIAL")"
    if [ "$got" != "$size" ]; then
        rm -f "$PHOTOS_PARTIAL"; PHOTOS_PARTIAL=""
        echo "  FAILED: got $got of $size bytes"
        return 1
    fi
    mv -f "$PHOTOS_PARTIAL" "$out"; PHOTOS_PARTIAL=""
    echo "  OK: $out"
}
