{
  config,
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

  wallpaperCycle = pkgs.callPackage ../tools/wallpaper-cycle/package.nix { };

  # Omarchy's Rust port of terminaltexteffects (LTO disabled for ~14s build).
  ttfx = pkgs.rustPlatform.buildRustPackage rec {
    pname = "ttfx";
    version = "0.5.1";
    src = pkgs.fetchFromGitHub {
      owner = "omacom";
      repo = "ttfx";
      rev = "v${version}";
      hash = "sha256-/cECljrthspJsg6fgWMm4QIv8V3FJLuP/pbZoRKFVAc=";
    };
    cargoHash = "sha256-xSv2a0Q1biE20cOHkSOADxFfRNYKH/1MNCA03hQX9pE=";
    CARGO_PROFILE_RELEASE_LTO = "false";
    CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
    doCheck = false;
  };

  screensaverBanner = pkgs.runCommand "screensaver-banner.txt" { } ''
    ${pkgs.toilet}/bin/toilet -f mono12 ${lib.escapeShellArg (lib.toUpper config.networking.hostName)} \
      | awk 'NF { found=1 } found { lines[n++]=$0; last=NF ? n : last } END { for (i=0; i<last; i++) print lines[i] }' \
      > "$out"
  '';

  screensaver = pkgs.callPackage ../tools/screensaver/package.nix {
    ttfxBin = "${ttfx}/bin/ttfx";
    bannerFile = "${screensaverBanner}";
  };

  hyprlandKeybinds = import ./hyprland-keybinds.nix { inherit lib; };
  noctaliaKeybindsGuide = pkgs.writeText "noctalia-keybinds" hyprlandKeybinds.guide;

  # Curated Omarchy wallpapers grouped by Noctalia palette preset (sparse checkout,
  # evaluated only on Hyprland hosts).
  omarchyWallpaperGroups = {
    tokyo-night = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Tokyo-Night";
      };
      files = [
        "0-liftoff.webp"
        "1-winding-road.webp"
        "3-swirl-buck.webp"
        "4-sunset-lake.webp"
        "5-omakub.webp"
        "6-oma-cityscape.jpg"
      ];
    };
    catppuccin = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Catppuccin";
      };
      files = [
        "1-totoro.webp"
        "2-waves.webp"
        "3-blue-eye.webp"
      ];
    };
    nord = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Nord";
      };
      files = [
        "0-city-view.webp"
        "1-rooftop-view.webp"
        "2-station-platform.webp"
      ];
    };
    gruvbox = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Gruvbox";
      };
      files = [
        "1-the-backwater.jpg"
        "2-rain-in-an-oak-forest.webp"
        "3-ordrup-krat.webp"
        "4-february-fill-dyke.webp"
        "5-november-morning.webp"
      ];
    };
    kanagawa = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Kanagawa";
      };
      files = [
        "1-kanagawa.jpg"
        "2-red-fuji.webp"
      ];
    };
    rose-pine = {
      favorite = {
        palette_source = "builtin";
        builtin_palette = "Rosé Pine";
      };
      files = [
        "1-misty-mountain-valley.webp"
        "2-pine-rose-canopy.webp"
        "3-dawn-lake-boats.webp"
        "4-morning-cranes.webp"
        "5-koi-lotus-pond.webp"
      ];
    };
    matte-black = {
      favorite = {
        palette_source = "wallpaper";
        wallpaper_scheme = "m3-monochrome";
      };
      files = [
        "0-ship-at-sea.jpg"
        "2-cliffside-lighthouse.webp"
        "3-abyssal-leviathan.webp"
      ];
    };
    vantablack = {
      favorite = {
        palette_source = "wallpaper";
        wallpaper_scheme = "m3-monochrome";
      };
      files = [
        "0-dot-hands.webp"
        "1-twisted-stairs.webp"
        "2-layers-deep.webp"
        "3-layers-stacked.webp"
      ];
    };
  };

  omarchyWallpapersSrc = pkgs.fetchFromGitHub {
    owner = "omacom";
    repo = "omarchy-themes-backgrounds";
    rev = "adcd8a03c90679fbceb816d90cb67e7e7a579583";
    sparseCheckout = builtins.attrNames omarchyWallpaperGroups;
    hash = "sha256-t4MUQEbA3ZlHoJkhtHxeeTxdlIEqTPgySDTqaWodMDw=";
  };

  # Verify at build time that every declared wallpaper exists in the sparse checkout.
  omarchyWallpapersDir = pkgs.runCommand "omarchy-wallpapers" { } (
    lib.concatStringsSep "\n" (
      lib.concatLists (
        lib.mapAttrsToList (
          dir: group:
          [ ''mkdir -p "$out/${dir}"'' ]
          ++ map (file: ''
            test -f "${omarchyWallpapersSrc}/${dir}/${file}"
            ln -s "${omarchyWallpapersSrc}/${dir}/${file}" "$out/${dir}/${file}"
          '') group.files
        ) omarchyWallpaperGroups
      )
    )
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
    nautilus
    slurp
    (tesseract.override {
      enableLanguages = [
        "eng"
        "fin"
      ];
    })
    screensaver
    wallpaperCycle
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
      xdg.configFile."hypr/keybinds.lua".text = hyprlandKeybinds.lua;

      # Point Ghostty and btop at Noctalia's generated themes declaratively so
      # Noctalia's template hooks live-reload without trying to edit read-only
      # Nix store symlinks (macOS and GNOME hosts keep the shared defaults).
      xdg.configFile."ghostty/config".source = pkgs.writeText "ghostty-config" (
        builtins.replaceStrings [ "theme=Ayu" ] [ "theme = noctalia" ] (
          builtins.readFile (flakeRoot + /config/ghostty/config)
        )
      );

      programs.btop.settings.color_theme = "noctalia";

      # Stable symlink into /nix/store so saved wallpaper paths survive GC.
      xdg.dataFile."wallpapers".source = omarchyWallpapersDir;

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
            launcher.dmenu.entry.keys = {
              label = "Keybinds";
              prefix = "keys";
              glyph = "keyboard";
              global = false;
              command = "cat ${noctaliaKeybindsGuide}";
              exec = "true";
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
          hooks = {
            colors_changed = [ "hyprctl reload" ];
            session_locked = [ "systemd-cat -t screensaver screensaver stop" ];
          };
          wallpaper = {
            directory = "${config.xdg.dataHome}/wallpapers";
            transition_duration = 500;
            transition_on_startup = false;
            automation.recursive = true;
            favorite = lib.concatLists (
              lib.mapAttrsToList (
                dir: group:
                map (
                  file:
                  {
                    path = "${config.xdg.dataHome}/wallpapers/${dir}/${file}";
                    theme_mode = "dark";
                  }
                  // group.favorite
                ) group.files
              ) omarchyWallpaperGroups
            );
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
          idle = {
            behavior_order = [
              "screensaver"
              "lock"
              "screen-off"
            ];
            behavior = {
              screensaver = {
                enabled = true;
                timeout = 180;
                action = "command";
                command = "systemd-cat -t screensaver screensaver start";
                resume_command = "systemd-cat -t screensaver screensaver stop";
              };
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
    };
}
