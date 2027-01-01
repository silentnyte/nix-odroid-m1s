{
  description = "A barebones bootable NixOS SD/eMMC image for the ODROID-M1S";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    uboot-src = {
      url = "github:Kwiboo/u-boot-rockchip/rk3xxx-2025.04";
      flake = false;
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    disko,
    ...
  } @ inputs: let
    forAllSystems = nixpkgs.lib.genAttrs [
      "x86_64-linux"
      "aarch64-linux"
    ];

    commonArgs = {inherit inputs;};
    diskoModule = disko.nixosModules.disko;
  in {
    nixosConfigurations = {
      # ── SD-card installer image ────────────────────────────────────────────────
      # Build with: nix build .#sdImage
      # The installer image does NOT mount the target disks at boot (enableConfig
      # = false); disko only runs when install-odroid is invoked.
      odroid-m1s-sdimage = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = commonArgs;
        modules = [
          diskoModule
          ./disko-nvme.nix # provides disko.devices (not active — enableConfig = false)
          ./configuration.nix
          ./sd-image.nix
          {disko.enableConfig = false;}
        ];
      };

      # ── Target: eMMC root + NVMe data subvolumes ───────────────────────────────
      # nixos-install target when NVMe is detected at install time.
      odroid-m1s-target = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = commonArgs;
        modules = [
          diskoModule
          ./disko-nvme.nix
          ./configuration.nix
        ];
      };

      # ── Target: all subvolumes on eMMC ────────────────────────────────────────
      # nixos-install target when no NVMe is present.
      odroid-m1s-target-mmc = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = commonArgs;
        modules = [
          diskoModule
          ./disko-mmc-only.nix
          ./configuration.nix
        ];
      };
    };

    # ── Package shortcuts ──────────────────────────────────────────────────────
    packages = forAllSystems (system: {
      inherit (self.nixosConfigurations.odroid-m1s-sdimage.config.system.build) sdImage;
      formatScriptTarget = self.nixosConfigurations.odroid-m1s-target.config.system.build.formatScript;
      mountScriptTarget = self.nixosConfigurations.odroid-m1s-target.config.system.build.mountScript;
      formatScriptMmc = self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.formatScript;
      mountScriptMmc = self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.mountScript;
      systemTarget = self.nixosConfigurations.odroid-m1s-target.config.system.build.toplevel;
      systemMmc = self.nixosConfigurations.odroid-m1s-target-mmc.config.system.build.toplevel;
      installScript = nixpkgs.lib.head (nixpkgs.lib.filter (p: (p.name or p.pname or "") == "install-odroid") self.nixosConfigurations.odroid-m1s-sdimage.config.environment.systemPackages);
      default = self.packages.${system}.sdImage;
    });

    # Development shell (optional but useful)
    devShells = forAllSystems (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
      in {
        default = pkgs.mkShell {
          NIX_CONFIG = "extra-experimental-features = nix-command flakes pipe-operators";
          packages = [
            # Core tools
            pkgs.nix
            pkgs.home-manager
            pkgs.git

            # Secrets management
            pkgs.sops
            pkgs.ssh-to-age
            pkgs.age
          ];
        };
      }
    );

    # Formatter for consistent code style (optional but recommended)
    formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.alejandra);
  };
}
