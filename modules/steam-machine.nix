{
  hasAmdGPU ? false,
  adminUsers ? [ ],
  virtualDisplay ? null,
}:
{
  currentSystemUser,
  config,
  pkgs,
  lib,
  ...
}:
let
  steamSessionPackage = pkgs.callPackage ./steam-session/package.nix {
    homeDirectory = config.users.users.steam-machine.home;
  };

  steamDisplayPackage =
    if virtualDisplay != null then
      pkgs.callPackage ./steam-display/package.nix {
        virtualConnector = virtualDisplay.connector;
        tvConnector = virtualDisplay.tvConnector;
        kvmConnector = virtualDisplay.kvmConnector;
      }
    else
      null;

  compatPaths = lib.makeSearchPathOutput "steamcompattool" "" (
    with pkgs;
    [
      proton-ge-bin
    ]
  );
in
{
  environment.systemPackages = [
    steamSessionPackage
  ]
  ++ lib.optional (steamDisplayPackage != null) steamDisplayPackage;

  security.sudo.extraRules =
    lib.optional (adminUsers != [ ]) {
      users = adminUsers;
      runAs = "steam-machine";
      commands = [
        {
          command = "${steamSessionPackage}/bin/steam-session-control";
          options = [
            "NOPASSWD"
            "NOSETENV"
          ];
        }
      ];
    }
    ++ lib.optional (steamDisplayPackage != null) {
      users = [ "steam-machine" ] ++ adminUsers;
      runAs = "root";
      commands = [
        {
          command = "${steamDisplayPackage}/bin/steam-display-control";
          options = [
            "NOPASSWD"
            "NOSETENV"
          ];
        }
      ];
    };

  # Prioritize the virtual streaming connector ahead of the TV and JetKVM so Gamescope
  # hot-switches onto it during streams without ever forcing the TV connector off.
  nixpkgs.overlays = lib.optional (virtualDisplay != null) (
    _: prev: {
      jovianPackages = prev.jovianPackages.overrideScope (
        _: prevJovian: {
          gamescope-session = prevJovian.gamescope-session.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace gamescope-session \
                --replace-fail "-O '*',eDP-1" "-O '${lib.concatStringsSep "," virtualDisplay.outputPriority}'"
            '';
          });
        }
      );
    }
  );

  users.groups."steam-machine" = { };
  users.users."steam-machine" = {
    isNormalUser = true;
    # steam-http-loader resolves steam on PATH. Reuse the Gamescope launcher.
    packages = [ pkgs.jovianPackages.steam ];
    extraGroups = [
      "audio"
      "networkmanager"
      "video"
      "input"
      "games"
    ];
    group = "steam-machine";
  };

  # if there is disk with label 'games', mounts it
  fileSystems."/mnt/games" = {
    device = "/dev/disk/by-label/games";
    fsType = "ext4";
    options = [
      "defaults"
      "nofail"
    ];
  };

  # and makes it group writeable and changes group to 'games'
  systemd.services.setup-games-perms = {
    after = [ "mnt-games.mount" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      chgrp games /mnt/games
      chmod 775 /mnt/games
      chmod g+s /mnt/games
    '';
  };

  users.groups.games = { };
  boot.kernelModules = [ "ntsync" ];

  users.users."${currentSystemUser}".extraGroups = [ "games" ];

  jovian = {
    hardware.has.amd.gpu = hasAmdGPU;
    hardware.amd.gpu.enableBacklightControl = false;
    steam = {
      autoStart = true;
      enable = true;
      user = "steam-machine";
      # Keep Plasma disabled: DrKonqi lacks display access in Gamescope and can
      # recursively report its own crashes, exhausting the user manager's units.
      # Related upstream bug: https://bugs.debian.org/1143811
      desktopSession = "gamescope-wayland";
      environment = {
        STEAM_EXTRA_COMPAT_TOOLS_PATHS = compatPaths;
        PROTON_FSR4_UPGRADE = "1";
      };
    };
    steamos = {
      useSteamOSConfig = false;
      enableBluetoothConfig = true;
      # SteamOS's kernel flags are tuned for the Steam Deck: its APU's shared memory, its panel's display engine and
      # an IOMMU turned off. A desktop GPU needs none of them
      enableDefaultCmdlineConfig = false;
      enableProductSerialAccess = true;
      enableSysctlConfig = true;
    };
  };

  # Jovian launches its own Steam. Keep 32-bit audio and LAN game transfers.
  programs.steam.enable = false;
  services.pipewire.alsa.support32Bit = true;
  networking.firewall.allowedUDPPorts = [ 27036 ];
  networking.firewall.allowedTCPPorts = [ 27040 ];

  # Gamescope has no desktop notification service; Sunshine can block its RTSP
  # worker on tray notifications: https://github.com/LizardByte/Sunshine/issues/4031
  services.sunshine.settings = {
    system_tray = false;
  }
  // lib.optionalAttrs (steamDisplayPackage != null) {
    global_prep_cmd = builtins.toJSON [
      {
        do = "${steamDisplayPackage}/bin/steam-display sunshine-do";
        undo = "${steamDisplayPackage}/bin/steam-display sunshine-undo";
      }
    ];
  };

  systemd.user.services.sunshine = lib.mkIf (steamDisplayPackage != null) {
    serviceConfig = {
      ExecStartPre = "-${steamDisplayPackage}/bin/steam-display sunshine-undo";
      ExecStopPost = "-${steamDisplayPackage}/bin/steam-display sunshine-undo";
    };
  };

  # Jovian enables SteamOS's screen reader by default; unused here, and it
  # would keep text-to-speech on.
  services.orca.enable = false;

  # doesn't build with 6.15 kernel currently, and not in use
  # hardware.xone.enable = true;

}
