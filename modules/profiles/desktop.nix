{
  pkgs,
  lib,
  isLinux,
  currentSystem,
  ...
}:
{
  imports = lib.optionals isLinux [
    ../nixos/graphical-defaults.nix
    ../hyprland.nix
  ];
  home-manager.sharedModules = [ ../home-manager/desktop.nix ];
  environment.systemPackages =
    with pkgs;
    lib.optionals isLinux [
      brave
      bitwarden-desktop
      wl-clipboard
      ghostty
      t3code.desktop
    ]
    ++ lib.optional (currentSystem == "x86_64-linux") spotify;
}
