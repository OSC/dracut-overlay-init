#!/bin/bash

# Mostly from https://share.google/aimode/wvg93nZbWns1WS8Pf

. /lib/dracut-lib.sh

_run_overlay_init() {
  local DISKS PARTS VG_NAME LV_NAME LV_SIZE LABEL dev sys_name PART LV_DEV
  local TIMEOUT elapsed

  VG_NAME=$(getarg rd.overlay.vg=)
  LV_NAME=$(getarg rd.overlay.lv=)
  LV_SIZE=$(getarg rd.overlay.size=)
  LABEL=$(getarg rd.overlay.label=)
  TIMEOUT=$(getarg rd.overlay.timeout=)

  [ -z "$VG_NAME" ] && VG_NAME="vg0"
  [ -z "$LV_NAME" ] && LV_NAME="lv_overlay"
  [ -z "$LV_SIZE" ] && LV_SIZE="50G"
  [ -z "$LABEL" ] && LABEL="OVERLAY"
  [ -z "$TIMEOUT" ] && TIMEOUT=30

  LV_DEV="/dev/${VG_NAME}/${LV_NAME}"

  # Ensure block devices are cold-plugged and settled now that udevd is running
  #info "Trigger udev block"
  #udevadm trigger --action=add --subsystem-match=block >/dev/null 2>&1
  #udevadm settle

  # Activate existing VGs in case the overlay LV already exists from a prior boot
  lvm vgchange -ay >/dev/null 2>&1
  udevadm settle

  # Skip partitioning unless rd.overlay.rebuild is explicitly enabled (1/yes/true)
  if ! getargbool 0 rd.overlay.rebuild; then
      mkdir -p /run/tmp_overlay
      mount "$LV_DEV" /run/tmp_overlay
      if [ -f /run/tmp_overlay/overlayfs/.wipe ]; then
          info "overlay-init: wipe detected, wiping overlay"
	  rm -rf /run/tmp_overlay/overlayfs
	  mkdir -p /run/tmp_overlay/overlayfs
      fi
      umount /run/tmp_overlay
      rmdir /run/tmp_overlay
      info "overlay-init: rd.overlay.rebuild not set, skipping disk partitioning"
      return 0
  fi

  info "overlay-init: rd.overlay.rebuild enabled, proceeding with full disk wipe and rebuild"

  # Collect target disks from rd.overlay.disk= (supports comma-separated or repeated args)
  DISKS=""
  for arg in $(getargs rd.overlay.disk=); do
      old_ifs="$IFS"
      IFS=","
      for d in $arg; do
          [ -n "$d" ] && DISKS="$DISKS $d"
      done
      IFS="$old_ifs"
  done

  # Auto-select all non-removable disks if rd.overlay.disk= is omitted
  if [ -z "$DISKS" ]; then
      for dev in /dev/nvme*n1 /dev/vd* /dev/sd*; do
          [ -b "$dev" ] || continue
          sys_name="${dev#/dev/}"
          if [ -r "/sys/block/$sys_name/removable" ] && [ "$(cat "/sys/block/$sys_name/removable")" = "0" ]; then
              DISKS="$DISKS $dev"
          fi
      done
  fi

  if [ -z "$DISKS" ]; then
      warn "overlay-init: no target block devices found for LABEL=$LABEL"
      return 0
  fi

  # Tear down the target VG name first in case it spans disks not listed or was active
  if lvm vgs "$VG_NAME" >/dev/null 2>&1; then
      lvm vgchange -an "$VG_NAME" >/dev/null 2>&1
      lvm vgremove -ff -y "$VG_NAME" >/dev/null 2>&1
  fi

  PARTS=""
  for DISK in $DISKS; do
      if [ ! -b "$DISK" ]; then
          warn "overlay-init: skipping missing block device $DISK"
          continue
      fi

      # Resolve symlinks (e.g., /dev/disk/by-id/...) to the kernel block device name
      REAL_DISK=$(readlink -f "$DISK")
      SYS_NAME="${DISK#/dev/}"

      # Tear down any LVM VGs/PVs on the disk or its existing partitions
      for node in "$REAL_DISK" "${REAL_DISK}"[0-9]* "${REAL_DISK}"p[0-9]*; do
          [ -b "$node" ] || continue
          existing_vg=$(lvm pvs --noheadings -o vg_name "$node" 2>/dev/null | grep -o '[^[:space:]]*')
          if [ -n "$existing_vg" ]; then
              lvm vgchange -an "$existing_vg" >/dev/null 2>&1
              lvm vgremove -ff -y "$existing_vg" >/dev/null 2>&1
          fi
          lvm pvremove -ff -y "$node" >/dev/null 2>&1
          wipefs -af "$node" >/dev/null 2>&1
      done

      # Wipe primary and backup GPT/MBR headers on the parent disk
      wipefs -af "$REAL_DISK" >/dev/null 2>&1

      # Issue TRIM/DISCARD on SSDs, NVMe, or discard-capable virtual disks
      DISCARD_MAX="/sys/block/${SYS_NAME}/queue/discard_max_bytes"
      if [ -r "$DISCARD_MAX" ] && [ "$(cat "$DISCARD_MAX")" -gt 0 ] 2>/dev/null; then
          info "overlay-init: discarding blocks on $REAL_DISK"
          blkdiscard -f "$REAL_DISK" >/dev/null 2>&1 || warn "overlay-init: blkdiscard failed on $REAL_DISK, continuing"
      fi

      partprobe "$REAL_DISK" >/dev/null 2>&1
      udevadm settle

      info "overlay-init: partitioning $REAL_DISK for LVM"
      parted -s -a optimal "$REAL_DISK" -- mklabel gpt || return 1
      parted -s -a optimal "$REAL_DISK" -- mkpart primary 1MiB 100% || return 1
      parted -s -a optimal "$REAL_DISK" -- set 1 lvm on || return 1

      partprobe "$REAL_DISK" || return 1

      case "$REAL_DISK" in
          *[0-9]) PART="${REAL_DISK}p1" ;;
          *)       PART="${REAL_DISK}1" ;;
      esac

      udevadm settle --exit-if-exists="$PART"

      if [ ! -b "$PART" ]; then
          warn "overlay-init: partition node $PART missing after partprobe"
          return 1
      fi

      # Wipe any residual signatures at the 1MiB partition offset before pvcreate
      wipefs -af "$PART" >/dev/null 2>&1
      lvm pvcreate -ff -y "$PART" >/dev/null 2>&1 || return 1
      PARTS="$PARTS $PART"
  done

  if [ -z "$PARTS" ]; then
      warn "overlay-init: no valid partitions created for $VG_NAME"
      return 1
  fi

  info "overlay-init: creating VG $VG_NAME across:$PARTS"
  # Intentionally unquoted $PARTS so each partition is passed as a separate argument
  # shellcheck disable=SC2086
  lvm vgcreate -y "$VG_NAME" $PARTS >/dev/null 2>&1 || return 1

  case "$LV_SIZE" in
      *%) lvm lvcreate -y -l "$LV_SIZE" -n "$LV_NAME" "$VG_NAME" >/dev/null 2>&1 || return 1 ;;
      *)  lvm lvcreate -y -L "$LV_SIZE" -n "$LV_NAME" "$VG_NAME" >/dev/null 2>&1 || return 1 ;;
  esac

  udevadm settle

  mkfs.ext4 -F -L "$LABEL" "$LV_DEV" >/dev/null 2>&1 || return 1

  # Ensure /dev/disk/by-label/$LABEL is populated before dmsquash-live runs
  udevadm trigger --action=add --subsystem-match=block
  udevadm settle

  elapsed=0
  while [ "$elapsed" -lt "$TIMEOUT" ] && [ ! -b "$LV_DEV" ]; do
      sleep 1
      elapsed=$((elapsed + 1))
  done
  mkdir -p /run/tmp_overlay
  mount "$LV_DEV" /run/tmp_overlay
  mkdir -p /run/tmp_overlay/overlayfs /run/tmp_overlay/ovlwork
  umount /run/tmp_overlay
  rmdir /run/tmp_overlay

  elapsed=0
  while [ "$elapsed" -lt "$TIMEOUT" ] && [ ! -b "/dev/disk/by-label/$LABEL" ]; do
      sleep 1
      elapsed=$((elapsed + 1))
  done

  [ -b "/dev/disk/by-label/$LABEL" ]
}

run_overlay_init() {
    local DONE_FLAG="/tmp/.overlay-init.done"
    local rc

    [ -f "$DONE_FLAG" ] && return 0

    _run_overlay_init
    rc=$?

    : > "$DONE_FLAG"
    return "$rc"
}

run_overlay_init
