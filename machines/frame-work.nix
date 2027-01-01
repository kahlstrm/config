{
  config,
  lib,
  pkgs,
  currentSystemUser,
  resolvedModules,
  ...
}:
{
  imports = [
    resolvedModules.mdatp
    resolvedModules.nixos-hardware.framework-amd-ai-300-series
    # Include the results of the hardware scan.
    ./hardware/frame-work.nix
    ../modules/nixos/workstation.nix
    # ../modules/binbash.nix
    ../modules/fingerprint.nix
    ../modules/intune.nix
    ../modules/linux-entra-sso
  ];

  # Override the AMD hardware module's 32-bit graphics default.
  hardware.graphics.enable32Bit = false;

  services.displayManager.noctalia-greeter.settings.output.scale =
    lib.mkIf config.programs.hyprland.enable 2.0;
  home-manager.users.${currentSystemUser} = lib.mkIf config.programs.hyprland.enable {
    programs.noctalia.settings.idle = {
      behavior_order = lib.mkAfter [ "battery-suspend" ];
      behavior.battery-suspend = {
        enabled = true;
        timeout = 900;
        action = "command";
        command = "${pkgs.systemd}/bin/systemctl --user start idle-suspend.service";
      };
    };

    systemd.user.services.idle-suspend = {
      Unit = {
        Description = "Lock and suspend after idle on battery";
        ConditionACPower = false;
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.noctalia}/bin/noctalia msg session lock-and-suspend";
      };
    };

    xdg.configFile."hypr/monitors.lua".text = ''
      hl.monitor({
          output   = "eDP-1",
          mode     = "2880x1920@120",
          position = "auto",
          scale    = 2,
      })
    '';
  };

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.initrd.luks.devices."luks-67130c52-43c6-40c3-a4af-c5d9b803aebd".device =
    "/dev/disk/by-uuid/67130c52-43c6-40c3-a4af-c5d9b803aebd";
  # Kernel modules now need a .ko.cer, which framework-laptop-kmod only installs from
  # nixpkgs#575818 on. Drop this once nixpkgs-unstable-nixos includes it.
  boot.kernelPackages = pkgs.linuxPackages_latest.extend (
    _: super: {
      framework-laptop-kmod = super.framework-laptop-kmod.overrideAttrs (old: {
        makeFlags = old.makeFlags ++ [
          "INSTALL_MOD_PATH=${placeholder "out"}"
          "INSTALL_MOD_DIR=extra"
          "DEPMOD=true"
        ];
        installPhase = null;
        installTargets = [ "modules_install" ];
      });
    }
  );
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  boot.extraModprobeConfig = ''
    options cfg80211 ieee80211_regdom=FI
    # Work around MT7925 Bluetooth timeouts after USB autosuspend (rhbug 2372880).
    options btusb enable_autosuspend=0
  '';
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  services.tailscale.enable = true;

  users.users.${currentSystemUser}.packages = with pkgs; [
    btop-rocm
    google-chrome
    slack
  ];
  services.mdatp.enable = true;

  environment.systemPackages = with pkgs; [
    # microsoft-edge
    rocmPackages.rocm-smi
    winbox4
    azure-cli
    (amp-cli.overrideAttrs (
      finalAttrs: _: {
        version = "0.0.1798704040-gbe0e13";
        src = pkgs.fetchurl {
          url = "https://static.ampcode.com/cli/${finalAttrs.version}/amp-linux-x64-baseline.gz";
          hash = "sha256-E1AHiGCfCE3rqrBxNIgLQObk33padS4G6TjNZ2x0jcY=";
        };
      }
    ))
    (pkgs.callPackage ../pkgs/amp-desktop.nix { })
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?

}
