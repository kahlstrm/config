{
  config,
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
{
  imports = [
    ./hardware/kiuas.nix
    ../modules/nixos/workstation.nix
  ];

  services.displayManager.noctalia-greeter.settings.output.scale =
    lib.mkIf config.programs.hyprland.enable 1.5;

  home-manager.users.${currentSystemUser} = lib.mkIf config.programs.hyprland.enable {
    # Match any connector because dual-GPU probe order can shift DP-2/DP-3 across boots.
    xdg.configFile."hypr/monitors.lua".text = ''
      hl.monitor({
          output   = "",
          mode     = "highrr",
          position = "auto",
          scale    = 1.5,
          vrr      = 0,
      })
    '';
  };

  # Bootloader and LUKS2 TPM2 unlock.
  boot.loader.efi.canTouchEfiVariables = true;
  boot.lanzaboote = {
    configurationLimit = 10;
    settings.editor = false;
  };
  boot.initrd.luks.devices."cryptroot".crypttabExtraOpts = [
    "tpm2-device=auto"
  ];

  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  boot.extraModprobeConfig = ''
    options cfg80211 ieee80211_regdom=FI
  '';

  security.tpm2.enable = true;
  security.apparmor.enable = true;
  security.protectKernelImage = true;

  boot.kernel.sysctl = {
    "kernel.kptr_restrict" = 2;
    "kernel.dmesg_restrict" = 1;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.tcp_syncookies" = 1;
  };

  # Match Windows's default local-time RTC so dual-booting does not skew the clock.
  time.timeZone = "Europe/Helsinki";
  time.hardwareClockInLocalTime = true;

  users.users.${currentSystemUser}.packages = with pkgs; [
    moonlight-qt
    nvtop
  ];

  environment.systemPackages = with pkgs; [
    efibootmgr
    tpm2-tools
    winbox4
  ];

  system.stateVersion = "26.11";
}
