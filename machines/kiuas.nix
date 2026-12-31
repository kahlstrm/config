{
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
let
  gib = 1024 * 1024 * 1024;
  useHyprland = true;
in
{
  imports = [
    ./hardware/kiuas.nix
    (if useHyprland then ../modules/hyprland.nix else ../modules/gnome.nix)
    ../modules/keyd.nix
  ];

  services.displayManager.noctalia-greeter.settings.output.scale = lib.mkIf useHyprland 1.5;

  home-manager.users.${currentSystemUser} = lib.mkIf useHyprland {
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

  nix.settings = {
    min-free = 20 * gib;
    max-free = 60 * gib;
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

  # Networking and VPN.
  networking.networkmanager.enable = true;
  services.netbird.enable = true;

  # Internationalisation.
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "fi_FI.UTF-8";
    LC_IDENTIFICATION = "fi_FI.UTF-8";
    LC_MEASUREMENT = "fi_FI.UTF-8";
    LC_MONETARY = "fi_FI.UTF-8";
    LC_NAME = "fi_FI.UTF-8";
    LC_NUMERIC = "fi_FI.UTF-8";
    LC_PAPER = "fi_FI.UTF-8";
    LC_TELEPHONE = "fi_FI.UTF-8";
    LC_TIME = "fi_FI.UTF-8";
  };

  services.fwupd.enable = true;
  services.printing.enable = true;

  # Sound with PipeWire.
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    description = "Kalle Ahlstrom";
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    packages = with pkgs; [
      telegram-desktop
      signal-desktop
      discord
      google-chrome
      moonlight-qt
      nvtop
    ];
  };

  environment.systemPackages = with pkgs; [
    efibootmgr
    tpm2-tools
    winbox4
  ];

  system.stateVersion = "26.11";
}
