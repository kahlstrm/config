{
  pkgs,
  lib,
  currentSystemUser,
  ...
}:
let
  noctaliaOfficialPlugins = pkgs.fetchFromGitHub {
    owner = "noctalia-dev";
    repo = "official-plugins";
    rev = "67999b93042f13db9406cb18daf1bdb73da425b1";
    hash = "sha256-Gx9Y3K7llq0EKdPswtdgsbTVsmRndgHAh2KSlPA/+tQ=";
  };

  noctaliaAllowedPlugins = [
    "wallhaven"
    "screen_recorder"
    "world_clock"
    "timer"
    "translator"
  ];

  # Expose only explicitly audited plugins as an immutable Nix store path source.
  noctaliaPluginsDir = pkgs.linkFarm "noctalia-plugins" (
    map (name: {
      inherit name;
      path = "${noctaliaOfficialPlugins}/${name}";
    }) noctaliaAllowedPlugins
  );
in
{
  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };

  # Promptless Wayland screen recording and replay buffer for noctalia/screen_recorder.
  programs.gpu-screen-recorder.enable = true;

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
    adw-gtk3
    adwaita-icon-theme
    adwaita-fonts
    glib
    imagemagick
    nautilus
    python3
    slurp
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
      flakeRoot,
      ...
    }:
    {
      xdg.configFile."hypr/hyprland.lua".source = flakeRoot + /config/hypr/hyprland.lua;

      # Point Ghostty and btop at Noctalia's generated themes declaratively so
      # Noctalia's template hooks live-reload without trying to edit read-only
      # Nix store symlinks (macOS and GNOME hosts keep the shared defaults).
      xdg.configFile."ghostty/config".source = pkgs.writeText "ghostty-config" (
        builtins.replaceStrings [ "theme=Ayu" ] [ "theme = noctalia" ] (
          builtins.readFile (flakeRoot + /config/ghostty/config)
        )
      );

      programs.btop.settings.color_theme = "noctalia";

      systemd.user.tmpfiles.rules = [
        "d ${config.home.homeDirectory}/Pictures/Wallpapers 0755 - - -"
      ];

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
            source = "builtin";
            builtin = "Ayu";
            pure_black_dark = false;
            terminal_colors = "standard";
            templates = {
              enable_builtin_templates = true;
              builtin_ids = [
                "hyprland"
                "gtk3"
                "gtk4"
                "ghostty"
                "btop"
              ];
              enable_community_templates = false;
            };
          };
          # Noctalia writes ~/.config/hypr/noctalia.lua atomically (replacing its inode),
          # so reload Hyprland explicitly after palette renders to update border colors.
          hooks.colors_changed = [ "hyprctl reload" ];
          wallpaper = {
            directory = "${config.home.homeDirectory}/Pictures/Wallpapers";
            transition_duration = 500;
            transition_on_startup = false;
          };
          bar = {
            order = [ "default" ];
            default = {
              position = "top";
              start = [
                "launcher"
                "wallpaper"
                "workspaces"
              ];
              center = [ "clock" ];
              end = [
                "media"
                "tray"
                "notifications"
                "network"
                "bluetooth"
                "volume"
                "brightness"
                "battery"
                "keyboard_layout"
                "control-center"
                "session"
              ];
            };
          };
          widget.keyboard_layout = {
            show_glyph = false;
            show_label = true;
            display = "short";
          };
          plugins = {
            auto_update = "none";
            enabled = map (name: "noctalia/${name}") noctaliaAllowedPlugins;
            source = [
              {
                name = "nix";
                kind = "path";
                location = "${noctaliaPluginsDir}";
                enabled = true;
              }
            ];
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
