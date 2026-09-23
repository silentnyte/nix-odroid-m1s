# disko-mmc-only.nix
# Disk layout when no NVMe is present — all subvolumes on eMMC.
#
# mmcblk0:
#   p1  BOOT       vfat 512M  →  /boot
#   p2  nixos-root btrfs      →  /  /nix  /persist/state /persist/storage
#
# The 16M gap at the start is left raw for the Rockchip U-Boot chain.
{
  lib,
  config,
  ...
}: {
  disko.devices = {
    disk = {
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
