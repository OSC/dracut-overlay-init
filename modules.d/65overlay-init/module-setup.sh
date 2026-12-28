#!/bin/bash

# Mostly from https://share.google/aimode/wvg93nZbWns1WS8Pf

check() {
    require_binaries blkid parted partprobe wipefs blkdiscard lvm mkfs.ext4 udevadm grep sleep || return 1
    return 0
}

depends() {
    echo "systemd udev-rules lvm"
    return 0
}

install() {
    inst_multiple blkid parted partprobe wipefs blkdiscard lvm mkfs.ext4 udevadm grep sleep
    # shellcheck disable=SC2154
    inst_hook initqueue 00 "$moddir/overlay-init.sh"
}
