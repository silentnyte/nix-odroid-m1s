# configuration.nix
# Barebones NixOS configuration for HardKernel ODROID-M1S.
#
# This configuration is shared between two nixosConfigurations in flake.nix:
#
#   odroid-m1s         — the SD-card installer image (sd-image.nix is also imported)
#   odroid-m1s-target  — the system that gets installed onto the eMMC by the
#                        installer.  Disko auto-generates fileSystems.* from
#                        disko.nix when enableConfig = true (the default).
{
  pkgs,
  lib,
  ...
}:
with lib; {
  imports = [];

  nixpkgs.hostPlatform = "aarch64-linux";

  # ODROID-M1S specific hardware config
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.supportedFilesystems = mkForce ["vfat" "ext4" "btrfs"];
  boot.kernelParams = [
    "debug"
    "console=ttyS2,1500000"
    "console=tty0"
    "drm.edid_firmware=HDMI-A-1:edid/1920x1080.bin"
    "video=HDMI-A-1:1920x1080@60"
  ];
  boot.initrd.availableKernelModules = [
    "nvme"
    "nvme-core"
    "phy-rockchip-naneng-combphy"
  ];
  boot.initrd.kernelModules = [
    "phy-rockchip-inno-hdmi"
    "rockchipdrm"
    "panfrost"
  ];

  # The target system does not need to grow a partition — disko manages the
  # disk layout declaratively.  The installer image also doesn't grow anything
  # (the SD card stays as-is).
  boot.growPartition = false;

  hardware.deviceTree.enable = true;
  hardware.deviceTree.name = "rockchip/rk3566-odroid-m1s.dtb";

  # Disable standard EFI bootloaders to avoid conflicts
  boot.loader.grub.enable = mkForce false;
  boot.loader.systemd-boot.enable = mkForce false;
  boot.loader.generic-extlinux-compatible.enable = mkDefault true;

  # Networking
  networking.hostName = "odroid-m1s";
  networking.useDHCP = mkDefault true;
  networking.interfaces.end0.useDHCP = mkDefault true;
  networking.nameservers = [
    "1.1.1.1"
    "8.8.8.8"
  ];
  networking.firewall.enable = false;

  # Time Zone and Locale defaults
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.supportedLocales = ["en_US.UTF-8/UTF-8"];

  # Essential system packages
  environment.systemPackages = with pkgs; [
    curl
    gitMinimal
    jq
    # nodejs
    # python3 # for ansible and scripting
    wget

    btrfs-progs
    dosfstools
    parted
  ];

  # Enable SSH for remote access
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "yes";
  };

  users.users.root.openssh.authorizedKeys.keys =
    if builtins.pathExists ./keys.nix
    then import ./keys.nix
    else [];

  users.extraUsers.root.initialPassword = pkgs.lib.mkForce "odroid";

  # Sudo requires no password for wheel group (admin)
  security.sudo.wheelNeedsPassword = false;

  # Enable unfree packages (required for Rockchip rkbin firmware blobs)
  nixpkgs.config.allowUnfree = true;

  # Nix configuration
  nix.settings = {
    trusted-users = [
      "root"
      "@wheel"
    ];
    experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operators"
    ];
    warn-dirty = false;
  };

  # Reduce image size by omitting documentation and extra features
  documentation.enable = false;
  documentation.nixos.enable = false;
  fonts.fontconfig.enable = mkForce false;
  programs.command-not-found.enable = false;
  programs.zsh.enable = mkForce false;
  appstream.enable = false;

  system.stateVersion = "25.11";
}
