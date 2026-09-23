#!/usr/bin/env bash
# install-odroid
#
# Installs NixOS from the running SD-card installer onto the ODROID-M1S
# internal eMMC (mmcblk0), optionally using NVMe (nvme0n1) for data subvolumes.
#
# Run as root after booting the installer SD card:
#   sudo install-odroid
#
# Steps:
#   1. Safety checks — refuse to run if booted from eMMC
#   2. Detect NVMe presence and select the appropriate disko script + system path
#   3. Partition and format disks with disko (mounts to /mnt)
#   4. Write U-Boot bootloader to eMMC raw sectors
#   5. Install NixOS via nixos-install
set -euo pipefail

EMMC="/dev/mmcblk0"
NVME="/dev/nvme0n1"
UBOOT="@uboot@"

DISKO_NVME_FORMAT="@diskoTargetFormat@"
DISKO_NVME_MOUNT="@diskoTargetMount@"
DISKO_MMC_FORMAT="@diskoMmcFormat@"
DISKO_MMC_MOUNT="@diskoMmcMount@"

SYSTEM_NVME="@systemTarget@"
SYSTEM_MMC="@systemMmc@"
SYSTEM_NVME_CLOSURE="@systemTargetClosure@"
SYSTEM_NVME_REGISTRATION="@systemTargetRegistration@"
SYSTEM_MMC_CLOSURE="@systemMmcClosure@"
SYSTEM_MMC_REGISTRATION="@systemMmcRegistration@"

# ── Parse arguments ───────────────────────────────────────────────────────────
FORCE_EMMC=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --emmc-only)
      FORCE_EMMC=true
      shift
      ;;
    -h|--help)
      echo "Usage: install-odroid [options]"
      echo ""
      echo "Options:"
      echo "  --emmc-only  Force installation to eMMC only, even if NVMe is detected."
      echo "  -h, --help   Show this help message."
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option $1" >&2
      exit 1
      ;;
  esac
done

# ── Safety checks ─────────────────────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Must be run as root." >&2
  exit 1
fi

# Refuse if we appear to have booted from the eMMC (would mean we're
# installing on top of our own running system).
ROOT_DEV=$(findmnt -n -o SOURCE /)
if [[ "$ROOT_DEV" == /dev/mmcblk0* ]]; then
  echo "ERROR: Root filesystem is on $ROOT_DEV (eMMC)." >&2
  echo "  Boot from the SD card installer before running this script." >&2
  exit 1
fi

if [[ ! -b "$EMMC" ]]; then
  echo "ERROR: eMMC block device $EMMC not found." >&2
  exit 1
fi

# ── Detect NVMe ───────────────────────────────────────────────────────────────
if [[ -b "$NVME" && "$FORCE_EMMC" == "false" ]]; then
  HAS_NVME=true
  TARGET_NAME="odroid-m1s-target"
  DISKO_FORMAT="$DISKO_NVME_FORMAT"
  DISKO_MOUNT="$DISKO_NVME_MOUNT"
  SYSTEM_PATH="$SYSTEM_NVME"
  SYSTEM_CLOSURE="$SYSTEM_NVME_CLOSURE"
  SYSTEM_REGISTRATION="$SYSTEM_NVME_REGISTRATION"
  echo "  NVMe detected at $NVME — data subvolumes will be placed on NVMe."
else
  HAS_NVME=false
  TARGET_NAME="odroid-m1s-target-mmc"
  DISKO_FORMAT="$DISKO_MMC_FORMAT"
  DISKO_MOUNT="$DISKO_MMC_MOUNT"
  SYSTEM_PATH="$SYSTEM_MMC"
  SYSTEM_CLOSURE="$SYSTEM_MMC_CLOSURE"
  SYSTEM_REGISTRATION="$SYSTEM_MMC_REGISTRATION"
  if [[ "$FORCE_EMMC" == "true" ]]; then
    echo "  Forced eMMC-only installation (ignoring NVMe)."
  else
    echo "  No NVMe detected — all subvolumes will be placed on eMMC."
  fi
fi

# ── Confirmation ──────────────────────────────────────────────────────────────
echo ""
echo "============================================================"
echo "  ODROID-M1S NixOS Installer"
echo "============================================================"
echo ""
echo "  Target eMMC   : $EMMC"
if $HAS_NVME; then
  echo "  Target NVMe   : $NVME"
fi
echo "  Flake target  : $TARGET_NAME"
echo "  U-Boot binary : $UBOOT/u-boot-rockchip.bin"
echo ""
echo "  WARNING: ALL DATA on the target disk(s) will be ERASED."
echo ""
read -r -p "Type 'yes' to continue: " confirm
if [[ "$confirm" != "yes" ]]; then
  echo "Aborted."
  exit 0
fi

# ── Step 1: Partition and format with disko ───────────────────────────────────
echo ""
echo "[1/3] Partitioning and formatting disks with disko..."

# Pre-wipe: zap partition tables and zero the first 10 MiB of each target disk
# to clear any stale filesystem superblocks and GPT headers (including backup GPT at the end).
# This ensures that disko's sgdisk commands start with a clean slate and do not abort on GPT warnings.
echo "  Pre-wiping $EMMC..."
sgdisk --zap-all "$EMMC" || :
dd if=/dev/zero of="$EMMC" bs=1M count=10 conv=fsync 2>/dev/null
if $HAS_NVME; then
  echo "  Pre-wiping $NVME..."
  sgdisk --zap-all "$NVME" || :
  dd if=/dev/zero of="$NVME" bs=1M count=10 conv=fsync 2>/dev/null
fi

# Run disko format script (partitions and filesystems)
"$DISKO_FORMAT"

# Run disko mount script (mount filesystems to /mnt)
"$DISKO_MOUNT"

echo "  Done."


# ── Step 2: Write U-Boot bootloader to eMMC raw sectors ──────────────────────
# This must happen AFTER disko writes the GPT partition table, since we're
# writing to the gap between GPT (ends ~sector 33) and first partition
# (starts at 16MiB = sector 32768). Disko does not touch this gap.
echo ""
echo "[2/3] Writing U-Boot bootloader to $EMMC (sector 64)..."
dd if="$UBOOT/u-boot-rockchip.bin" of="$EMMC" bs=512 seek=64 conv=notrunc,fsync
echo "  Done."

# ── Step 3: Install NixOS ─────────────────────────────────────────────────────
echo ""
echo "[3/3] Installing NixOS ($TARGET_NAME)..."

# nixos-install re-evaluates /mnt/etc/nixos/configuration.nix even when
# --system is provided, causing assertion failures with a stub config.
# Bypass it entirely: copy the closure, register the profile, then activate.

# 1. Copy the target system closure into the target nix store.
# Since we pre-generated the list of paths in the closure at build time,
# we read it directly from the file to avoid relying on nix-store queries.
echo "  Copying system closure to /mnt/nix/store (this may take a few minutes)..."
mkdir -p /mnt/nix/store
while IFS= read -r p; do
  [ -e "/mnt$p" ] || cp -a "$p" "/mnt$p"
done < "$SYSTEM_CLOSURE"

# 2. Register the closure in the target Nix database.
# This ensures that Nix commands on the target system recognize the installed packages.
echo "  Registering system closure in Nix database..."
mkdir -p /mnt/nix/var/nix/db
nix-store --load-db < "$SYSTEM_REGISTRATION"

# 3. Set up the system profile symlinks (nix-env --store is also unavailable)
mkdir -p /mnt/nix/var/nix/profiles
ln -sfn "$SYSTEM_PATH" /mnt/nix/var/nix/profiles/system-1-link
ln -sfn system-1-link  /mnt/nix/var/nix/profiles/system

# 4. Required NixOS installation marker
mkdir -p /mnt/etc
touch /mnt/etc/NIXOS

# 5. Activate: sets up /etc symlinks, writes extlinux.conf to /boot, etc.
# nixos-enter handles the proc/sys/dev/run bind mounts automatically.
NIXOS_INSTALL_BOOTLOADER=1 nixos-enter --root /mnt -- \
  /nix/var/nix/profiles/system/bin/switch-to-configuration boot
echo "  Done."

echo ""
echo "============================================================"
echo "  Installation complete!"
echo "  Remove the SD card and power-cycle the board."
echo "  The ODROID-M1S will boot NixOS from eMMC."
echo "============================================================"
