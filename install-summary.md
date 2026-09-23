# ODROID-M1S NixOS Installer - Troubleshooting & Fixes Summary

This document summarizes the issues identified and resolved during the configuration and debugging of the declarative NixOS installer for the HardKernel ODROID-M1S.

---

## 1. Safety Checks & Loop Re-wipes

- **Symptom:** During installation, the partitioning and mounting phase would repeatedly wipe the disks or abort unexpectedly.
- **Root Cause:** The installer script combined disko format and mount operations into a single execution. Under certain fallback paths, running it multiple times caused disko to perform destructive formats mid-install.
- **Fix:**
  - Split disko operations into two distinct steps: format (`DISKO_FORMAT`) and mount (`DISKO_MOUNT`).
  - Replaced the combined `diskoScript` invocation in [install-odroid.sh](file:///persist/storage/nix-platform/nix-odroid-m1s/install-odroid.sh) with separate variables for the format and mount scripts.

---

## 2. GPT Headers Conflicts on Pre-wipe

- **Symptom:** Partitioning aborted with `sgdisk` error messages regarding backup GPT headers and corrupt MBR formats.
- **Root Cause:** Standard disko formatting uses `sgdisk --clear`. If a disk had existing partitions, the backup GPT header at the very end of the disk was not overwritten by a simple clear operation, causing `sgdisk` to abort under `set -e` due to safety/validation warnings.
- **Fix:** Added `sgdisk --zap-all` on target disks (`/dev/mmcblk0` and `/dev/nvme0n1`) and a zeroing step (`dd if=/dev/zero ... count=10`) in the pre-wipe block to completely clean old GPT signatures before running disko.

---

## 3. Read-Only DB & Closure Copy Failures

- **Symptom:**
  - The installer failed to resolve the system paths list via `nix-store -qR`.
  - `cp` commands failed with `"No such file or directory"` when trying to copy individual files to `/mnt/nix/store/...`.
- **Root Cause:**
  - The installer runs inside a read-only Nix store environment where `nix-store` queries are blocked or unsupported.
  - The `/mnt/nix/store` directory did not exist on the freshly formatted, empty Btrfs target subvolume.
- **Fix:**
  - Pre-generated target system store path lists and database registration logs on the host at build time using `pkgs.closureInfo` inside [sd-image.nix](file:///persist/storage/nix-platform/nix-odroid-m1s/sd-image.nix).
  - Added `mkdir -p /mnt/nix/store` before starting the copy loop.
  - Registered the closure in the target database using `nix-store --load-db`.

---

## 4. Post-Install Boot Failures (Stage 1 /init Not Found)

- **Symptom:** When booting from eMMC (with SD card removed), the system flashed LEDs and was unreachable over the network (ARP/ping failed, no DHCP lease).
- **Root Cause:** The target configuration places `/` on eMMC and `/nix` on NVMe. Because `/nix` is on a separate physical disk, the initrd (stage 1 boot) must mount it before executing `/nix/store/.../init` to transition to stage 2. Without `neededForBoot = true`, NixOS stage 1 boot could not find the Nix store and halted/hung.
- **Fix:** Added `{ fileSystems."/nix".neededForBoot = true; }` inline to both target system configurations (`odroid-m1s-target` and `odroid-m1s-target-mmc`) in [flake.nix](file:///persist/storage/nix-platform/nix-odroid-m1s/flake.nix).

---

## 5. NVMe Boot Failures (Missing PCIe PHY Module in Stage 1)

- **Symptom:** After correcting the `neededForBoot` option, the system still failed to boot into NixOS when using the NVMe configuration (`odroid-m1s-target`), whereas `emmc-only` booted successfully.
- **Root Cause:** The Rockchip DesignWare PCIe controller is built directly into the kernel, but the combination PHY driver (`phy_rockchip_naneng_combphy`) is compiled as a module. Because it was not loaded during stage 1 (initrd), the PCIe controller probe deferred indefinitely, preventing the NVMe SSD from being detected in stage 1.
- **Fix:** Added `"phy-rockchip-naneng-combphy"` to `boot.initrd.availableKernelModules` in [configuration.nix](file:///persist/storage/nix-platform/nix-odroid-m1s/configuration.nix) so it is packed into the initrd.

---

## 6. HDMI Console Inactivity (EDID Handshake Failure)

- **Symptom:** The HDMI display output is blank during boot and console logins. Checking status via sysfs shows the display is physically `connected` but `modes` is empty.
- **Root Cause:** The Linux DRM driver requires reading the display's EDID (Extended Display Identification Data) over the DDC (I2C) channel to determine supported screen resolutions. If this handshake fails (due to cables, switches, or monitor compatibility), no video signal is output.
- **Fix:** Added `"video=HDMI-A-1:1920x1080M@60"` to `boot.kernelParams` in [configuration.nix](file:///persist/storage/nix-platform/nix-odroid-m1s/configuration.nix) to bypass EDID queries and force a standard 1080p output resolution.

---

## 7. Verification Commands & Usage

### Format & Lint Checking

Verify Nix code consistency with `alejandra` and check the flake:

```bash
nix shell nixpkgs#alejandra -c alejandra *.nix
nix flake check --keep-going
```

### Build & Deploy Installer Script

To build the updated installer package and copy it to the board:

```bash
# 1. Build installer package on host
nix build .#installScript -o result-install-script

# 2. Copy the closure to the running installer board
nix copy --to ssh://root@192.168.1.XXX ./result-install-script --no-check-sigs

# 3. On the board, execute the resulting store path script
/nix/store/m5ag6ywa8qyfpy76kwi25p4s2cvf9s1b-install-odroid/bin/install-odroid

systemctl poweroff --force
systemctl reboot --force
```
