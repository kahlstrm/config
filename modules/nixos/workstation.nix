{
  config,
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
let
  gib = 1024 * 1024 * 1024;
in
{
  imports = [ ../keyd.nix ];

  users.users.${currentSystemUser} = {
    description = "Kalle Ahlstrom";
    extraGroups = [ "networkmanager" ];
    packages = lib.mkBefore (
      with pkgs;
      [
        telegram-desktop
        signal-desktop
        discord
        google-chrome
      ]
    );
  };

  nix.settings = {
    min-free = 20 * gib;
    max-free = 60 * gib;
  };

  networking.networkmanager.enable = true;
  services.netbird.enable = true;
  services.fwupd.enable = true;
  services.printing.enable = true;
  virtualisation.docker.enable = true;

  # Sound with PipeWire.
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = config.hardware.graphics.enable32Bit;
    pulse.enable = true;
  };
}
