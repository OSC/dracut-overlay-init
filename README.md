# dracut-overlay-init

A dracut module that creates and initializes a LVM-based overlay filesystem during boot. This is designed for stateless, diskless, or ephemeral compute nodes where a persistent overlay layer is needed on top of a read-only root filesystem.

## Table of Contents

- [Overview](#overview)
- [Installation](#installation)
- [Building the Initramfs](#building-the-initramfs)
- [Required Dracut Boot Flags](#required-dracut-boot-flags)
- [Kernel Parameters](#kernel-parameters)
- [Usage Examples](#usage-examples)
- [Optional: NFS Mount Options Support](#optional-nfs-mount-options-support)

## Overview

The `65overlay-init` dracut module:

1. Creates an LVM volume group and logical volume on specified block devices
2. Formats the logical volume with ext4
3. Sets up the directory structure for an overlay filesystem (`/overlayfs` with `upperdir` and `workdir`)
4. Makes the volume available via `/dev/disk/by-label/<LABEL>` for dracut's live overlay mechanism

The module integrates with dracut's `rd.live.overlay` mechanism to provide a writable overlay layer for stateless boot configurations.

## Installation

### From Source

Install the module using `make`:

```bash
sudo make install
```

This installs:
- Module files to `/usr/lib/dracut/modules.d/65overlay-init/`
- Patch script to `/usr/share/65overlay-init/`

### From RPM Package

Download the latest RPM from the [GitHub Releases page](https://github.com/OSC/dracut-overlay-init/releases) and install:

```bash
VERSION=$(curl -sL https://api.github.com/repos/OSC/dracut-overlay-init/releases/latest | jq -r '.tag_name')

sudo dnf install https://github.com/OSC/dracut-overlay-init/releases/latest/download/dracut-overlay-init-$VERSION-1.noarch.rpm
```

## Building the Initramfs

Example command to generate the dracut initramfs with the overlay-init module:

```bash
dracut --add "dmsquash-live livenet network base nfs lvm biosdevname systemd kernel-modules overlay-init" \
  --add-drivers "overlay squashfs" \
  --install "basename" \
  --kver $(basename /lib/modules/*) \
  --no-hostonly \
  -f
```

## Required Dracut Boot Flags

The following kernel boot parameters are **required** for this module to function:

| Flag | Example | Description |
|------|---------|-------------|
| `root=live:*` | `root=live:nfs://server:/path/to/root.squashfs` | Specifies the live root filesystem (NFS, HTTP, local, etc.) |
| `rd.lvm=1` | `rd.lvm=1` | Enables LVM support in initramfs (required for overlay volume) |
| `rd.live.overlay` | `rd.live.overlay=LABEL=OVERLAY:/overlayfs` | Enables dracut live overlay with the overlay filesystem path |
| `rd.live.overlay.overlayfs=1` | `rd.live.overlay.overlayfs=1` | Enables overlayfs backend for the live overlay (instead of AFS) |

The `LABEL` on `rd.live.overlay` must match the `rd.overlay.label` value.

### Example Complete Boot Configuration

```bash
menuentry 'openchami overlay boot' {
    linuxefi /images/vmlinuz \
        root=live:nfs://server:/path/to/root.squashfs:vers=3,tcp,ro,nolock \
        rd.lvm=1 \
        rd.live.overlay=LABEL=OVERLAY:/overlayfs \
        rd.live.overlay.overlayfs=1 \
        rd.overlay.label=OVERLAY \
        rd.overlay.disk=/dev/nvme0n1
    initrdefi /images/initramfs.img
}
```

## Kernel Parameters

### overlay-init Configuration Parameters

These parameters configure the `65overlay-init` module specifically (all optional with defaults):

| Parameter | Default | Description |
|-----------|---------|-------------|
| `rd.overlay.vg` | `vg0` | Volume group name to create |
| `rd.overlay.lv` | `lv_overlay` | Logical volume name to create |
| `rd.overlay.size` | `50G` | Logical volume size (supports `%` for percentage) |
| `rd.overlay.label` | `OVERLAY` | Filesystem label for the overlay volume |
| `rd.overlay.timeout` | `30` | Timeout in seconds waiting for devices to settle |
| `rd.overlay.disk` | (auto-detected) | Target disk(s) for partitioning. Comma-separated or repeat parameter. If omitted, auto-selects all non-removable disks |
| `rd.overlay.rebuild` | `0` | If set to `1`, `yes`, or `true`, performs full disk wipe and rebuild. Without this, the script checks for a `.wipe` flag file |

### Special Flag File

When `rd.overlay.rebuild` is **not** enabled, the script checks for `.wipe` in the overlay root. If this file exists:
- The overlay filesystem is wiped (removes `/overlayfs` directory contents)
- Fresh directory structure is created
- Boot continues without repartitioning

This allows for controlled overlay resets without full disk repartitioning.

From the Live OS you touch the file under root:

```bash
sudo touch /.wipe
```

## Usage Examples

### Basic Usage (Auto-detect Disks)

Boot with automatic disk detection (selects all non-removable disks):

```
linux ... rd.lvm=1 rd.live.overlay=LABEL=OVERLAY:/overlayfs rd.overlay.label=OVERLAY
```

### Specify Target Disk

Explicitly specify the disk to use for the overlay volume:

```
linux ... rd.lvm=1 rd.live.overlay=LABEL=OVERLAY:/overlayfs \
  rd.overlay.label=OVERLAY rd.overlay.disk=/dev/nvme0n1
```

### Multiple Disks (RAID-like LVM)

Use multiple disks for the volume group:

```
linux ... rd.lvm=1 rd.live.overlay=LABEL=OVERLAY:/overlayfs \
  rd.overlay.label=OVERLAY \
  rd.overlay.disk=/dev/nvme0n1,/dev/nvme1n1
```

Or using repeated parameters:

```
linux ... rd.overlay.disk=/dev/nvme0n1 rd.overlay.disk=/dev/nvme1n1
```

### Custom Volume Size

Specify a custom size (supports absolute values or percentage):

```bash
# 100GB volume
rd.overlay.size=100G

# Use 90% of available space
rd.overlay.size=90%
```

### Rebuild/Repartition Disk

Force full disk wipe and repartitioning:

```
linux ... rd.overlay.rebuild=1 rd.overlay.disk=/dev/nvme0n1
```

This will:
1. Wipe all partition tables and LVM metadata
2. Create new GPT partition
3. Initialize LVM physical volume
4. Create volume group and logical volume
5. Format with ext4

### Custom Volume Group and Logical Volume Names

```
linux ... rd.overlay.vg=vg_overlay rd.overlay.lv=lv_data rd.overlay.size=25G
```

## Optional: NFS Mount Options Support

If you plan to use NFS as your live root filesystem **with mount options specified in the URL**, you must apply the patch in `patches/dracut-patch.py`.

**When is it needed?**
- Using `root=live:nfs://server:/path/to/file.squashfs:vers=3,tcp,ro,...` with NFS mount options
- The options are embedded after the path (after the colon)

**When is it NOT needed?**
- Using non-NFS roots (squashfs from HTTP, local ISO, etc.)
- Using NFS without custom mount options

**Applying the patch:**

```bash
python3 patches/dracut-patch.py
```

If using `make install` or the released RPM:

```bash
python3 /usr/share/65overlay-init/dracut-patch.py
```

This patches `/usr/lib/dracut/modules.d/45url-lib/url-lib.sh` to properly parse NFS URLs with embedded mount options.
