{
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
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
    cursorTheme = {
      package = pkgs.adwaita-icon-theme;
      name = "Adwaita";
    };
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

  # Legible VT console font for emergency/TTY use on 4K displays.
  console = {
    packages = [ pkgs.terminus_font ];
    font = lib.mkDefault "${pkgs.terminus_font}/share/consolefonts/ter-v32n.psf.gz";
  };

  # Keyring, SSH agent (gcr-ssh-agent follows gnome-keyring), and filesystem integration.
  services.gnome.gnome-keyring.enable = true;
  services.gvfs.enable = true;
  services.udisks2.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };
  security.polkit.enablePkexecWrapper = true;

  # Run Chromium/Electron apps natively on Wayland for crisp fractional scaling.
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  environment.systemPackages = with pkgs; [
    adwaita-icon-theme
    adwaita-fonts
    glib
    nautilus
  ];

  xdg.portal.config.hyprland = {
    default = [
      "hyprland"
      "gtk"
    ];
    "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
  };

  home-manager.users.${currentSystemUser} =
    {
      config,
      useOutOfStoreSymlink,
      flakeRoot,
      ...
    }:
    let
      nixosConfigLocation = "${config.home.homeDirectory}/config";
    in
    {
      xdg.configFile."hypr/hyprland.lua".source =
        if useOutOfStoreSymlink then
          config.lib.file.mkOutOfStoreSymlink "${nixosConfigLocation}/config/hypr/hyprland.lua"
        else
          (flakeRoot + /config/hypr/hyprland.lua);

      dconf.settings."org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
        gtk-enable-primary-paste = false;
      };

      programs.noctalia = {
        enable = true;
        systemd.enable = true;
        checkConfig = true;
        settings = {
          shell = {
            clipboard_enabled = false;
            clipboard_keep_from_closed_apps = true;
            launch_apps_as_systemd_services = true;
            polkit_agent = true;
            animation = {
              enabled = true;
              speed = 2.5;
            };
          };
          theme = {
            mode = "dark";
          };
          lockscreen = {
            grace_period_seconds = 0;
            transition = [ ];
            transition_duration = 0;
          };
          idle.behavior = {
            lock = {
              enabled = true;
              timeout = 300;
              action = "lock";
            };
            "screen-off" = {
              enabled = true;
              timeout = 330;
              locked_timeout = 30;
              action = "screen_off";
            };
          };
        };
      };
    };
}
