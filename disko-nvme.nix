# disko-nvme.nix
# Disk layout when NVMe is present.
#
# mmcblk0:
#   p1  BOOT       vfat 512M    →  /boot
#   p2  nixos-root btrfs        →  /  (@root)
#
# nvme0n1:
#   p1  nixos-data btrfs        →  /nix /persist/state /persist/storage
#
# The 16M gap at the start of mmcblk0 is intentionally left raw for
# the Rockchip U-Boot chain written by the installer script via dd.
{
  lib,
  config,
  ...
}: {
  disko.devices = {
    disk = {
      # ── eMMC ────────────────────────────────────────────────────────────
      main = {
        type = "disk";
        device = "/dev/mmcblk0";
        content = {
          type = "gpt";
          partitions = {
            BOOT = {
              priority = 1;
              start = "16M";
              size = "512M";
              content = {
                type = "filesystem";
                format = "vfat";
                extraArgs = ["-n" "BOOT" "-F" "32"];
                mountpoint = "/boot";
                mountOptions = ["umask=0077"];
              };
            };
            nixos-root = {
              priority = 2;
              size = "100%";

              content = {
                type = "btrfs";
                extraArgs = ["-f" "-L" "nixos-root"];
                subvolumes = {
                  "@root" = {
                    mountpoint = "/";
                    mountOptions = ["compress=zstd:1" "noatime"];
                  };
                };
              };
            };
          };
        };
      };

      # ── NVMe ────────────────────────────────────────────────────────────
      data = {
        type = "disk";
        device = "/dev/nvme0n1";
        content = {
          type = "gpt";
          partitions = {
            nixos-data = {
              size = "100%";

              content = {
                type = "btrfs";
                extraArgs = ["-f" "-L" "nixos-data"];
                subvolumes = {
                  "@nix" = {
                    mountpoint = "/nix";
                    mountOptions = ["compress=zstd:1" "noatime"];
                  };
                  "@state" = {
                    mountpoint = "/persist/state";
                    mountOptions = ["compress=zstd:1" "noatime"];
                  };
                  "@storage" = {
                    mountpoint = "/persist/storage";
                    mountOptions = ["compress=zstd:1" "noatime"];
                  };
                };
              };
            };
          };
        };
      };
    };
  };

  fileSystems = lib.mkIf config.disko.enableConfig {
    "/nix".neededForBoot = true;
    "/persist/state".neededForBoot = true;
    "/persist/storage".neededForBoot = true;
  };
}
