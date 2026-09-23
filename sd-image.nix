# sd-image.nix
# Custom SD/eMMC installer image for HardKernel ODROID-M1S.
#
# Produces a bootable SD card image. On first boot, SSH in as root and run:
#   sudo install-odroid
#
# The installer script auto-detects NVMe and calls the appropriate disko
# target (odroid-m1s-target or odroid-m1s-target-mmc).
{
  lib,
  pkgs,
  inputs,
  modulesPath,
  ...
}:
with lib; let
  uboot = pkgs.buildUBoot {
    extraMakeFlags = [
      "ROCKCHIP_TPL=${pkgs.rkbin}/bin/rk35/rk3566_ddr_1056MHz_v1.23.bin"
    ];
    extraMeta = {
      platforms = ["aarch64-linux"];
      license = licenses.unfreeRedistributableFirmware;
    };
    src = inputs.uboot-src;
    version = inputs.uboot-src.rev or "dirty";
    defconfig = "odroid-m1s-rk3566_defconfig";
    filesToInstall = [
      "u-boot.bin"
      "u-boot-rockchip.bin"
      "idbloader.img"
      "u-boot.itb"
    ];
    BL31 = "${pkgs.rkbin}/bin/rk35/rk3568_bl31_v1.44.elf";
  };

  targetClosure = pkgs.closureInfo {
    rootPaths = [inputs.self.nixosConfigurations.odroid-m1s-target.config.system.build.toplevel];
  };
  mmcClosure = pkgs.closureInfo {
    rootPaths = [inputs.self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.toplevel];
  };

  # Install script — substitutes @uboot@ and pre-built targets/scripts at build time.
  # pkgs.replaceVars validates that all @var@ tokens are covered (strict mode).
  installScript = pkgs.runCommand "install-odroid" {} ''
    mkdir -p $out/bin
    cp ${pkgs.replaceVars ./install-odroid.sh {
      inherit uboot;
      diskoTargetFormat = inputs.self.nixosConfigurations.odroid-m1s-target.config.system.build.formatScript;
      diskoTargetMount = inputs.self.nixosConfigurations.odroid-m1s-target.config.system.build.mountScript;
      diskoMmcFormat = inputs.self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.formatScript;
      diskoMmcMount = inputs.self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.mountScript;
      systemTarget = inputs.self.nixosConfigurations.odroid-m1s-target.config.system.build.toplevel;
      systemMmc = inputs.self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.toplevel;
      systemTargetClosure = "${targetClosure}/store-paths";
      systemTargetRegistration = "${targetClosure}/registration";
      systemMmcClosure = "${mmcClosure}/store-paths";
      systemMmcRegistration = "${mmcClosure}/registration";
    }} \
      $out/bin/install-odroid
    chmod +x $out/bin/install-odroid
  '';
in {
  imports = [
    (modulesPath + "/installer/sd-card/sd-image-aarch64.nix")
  ];

  # Allow missing modules closure for custom kernels if needed
  nixpkgs.overlays = [
    (_final: super: {
      makeModulesClosure = x: super.makeModulesClosure (x // {allowMissing = true;});
    })
  ];

  sdImage = {
    compressImage = false;
    firmwarePartitionOffset = 16;
    firmwareSize = 64;
    populateFirmwareCommands = ''
      cp ${uboot}/u-boot.bin firmware/
      cp ${uboot}/u-boot-rockchip.bin firmware/
    '';

    # Write the combined U-Boot binary to sector 64 of the raw SD image.
    # Sector 64 (seek=64 × 512 bytes = 32 KiB) is the standard Rockchip offset.
    postBuildCommands = ''
      dd if=${uboot}/u-boot-rockchip.bin of=$img bs=512 seek=64 conv=notrunc
    '';
  };

  # Tools available in the installer environment
  environment.systemPackages = [
    uboot
    pkgs.btrfs-progs
    pkgs.disko
    pkgs.dosfstools
    pkgs.gitMinimal
    pkgs.nixos-install-tools
    pkgs.parted
    installScript
  ];

  # Expose uboot to environment for manual flashing if needed (u-boot-rockchip.bin)
  system.build.uboot = uboot;
}
