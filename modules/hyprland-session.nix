{
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
let
  cursorTheme = {
    package = pkgs.adwaita-icon-theme;
    name = "Adwaita";
  };
  hyprlandKeybinds = import ./hyprland-keybinds.nix { inherit lib; };
in
{
  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };

  programs.noctalia = {
    enable = true;
    recommendedServices.enable = true;
    # Managed by Home Manager below so config.toml changes trigger restarts
    # and run build-time `noctalia config validate`.
    systemd.enable = false;
  };

  services.displayManager.noctalia-greeter = {
    enable = true;
    passwordlessSyncUsers = [ currentSystemUser ];
    inherit cursorTheme;
    settings = {
      session.default = "hyprland-uwsm";
      user.default = currentSystemUser;
      appearance = {
        theme_mode = "dark";
        hide_logo = true;
        scheme_selector_position = "hidden";
      };
      pointer.accel_profile = "flat";
      keyboard.layout = "us,fi";
      idle.timeout = 300;
    };
  };

  services.gnome.gnome-keyring.enable = true;

  xdg.portal.config.hyprland = {
    default = [
      "hyprland"
      "gtk"
    ];
    "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
  };

  home-manager.users.${currentSystemUser} =
    { config, flakeRoot, ... }:
    {
      home.pointerCursor = cursorTheme // {
        enable = true;
        size = 24;
      };
      home.sessionVariables.HYPRCURSOR_SIZE = config.home.pointerCursor.size;

      xdg.configFile."hypr/hyprland.lua".source = flakeRoot + /config/hypr/hyprland.lua;
      xdg.configFile."hypr/keybinds.lua".text = hyprlandKeybinds.lua;

      programs.noctalia = {
        enable = true;
        systemd.enable = true;
        checkConfig = true;
      };
    };
}
