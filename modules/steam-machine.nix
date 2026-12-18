{
  hasAmdGPU ? false,
  adminUsers ? [ ],
}:
{
  currentSystemUser,
  config,
  pkgs,
  lib,
  isStable,
  ...
}:
let
  steamSessionPackage = pkgs.callPackage ./steam-session/package.nix {
    homeDirectory = config.users.users.steam-machine.home;
  };

  compatPaths = lib.makeSearchPathOutput "steamcompattool" "" (
    with pkgs;
    [
      proton-ge-bin
    ]
  );
in
{
  environment.systemPackages = [ steamSessionPackage ];
  security.sudo.extraRules = lib.optional (adminUsers != [ ]) {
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
  };

  users.groups."steam-machine" = { };
  users.users."steam-machine" = {
    isNormalUser = true;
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
  boot.kernelModules = lib.optionals (!isStable) [ "ntsync" ];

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

  programs.steam.localNetworkGameTransfers.openFirewall = true;

  # Gamescope has no desktop notification service; Sunshine can block its RTSP
  # worker on tray notifications: https://github.com/LizardByte/Sunshine/issues/4031
  services.sunshine.settings.system_tray = false;

  # Jovian enables SteamOS's screen reader by default; unused here, and it
  # would keep text-to-speech on.
  services.orca.enable = false;

  programs.alvr.enable = true;
  # ALVR pins FFmpeg 6.0. Backport SVT-AV1 end-of-stream handling and
  # retain the compatibility and subtitle fixes dropped in nixpkgs 6.1.7.
  programs.alvr.package = pkgs.alvr.override {
    ffmpeg-alvr = pkgs.alvr.ffmpeg-alvr.overrideAttrs (old: {
      patches =
        old.patches
        ++ lib.optionals (old.version == "6.0") [
          (pkgs.fetchpatch2 {
            name = "svt-av1-eos.patch";
            url = "https://github.com/FFmpeg/FFmpeg/commit/69dd1ce610fcffec453a0663c613c9b13165fd9e.patch";
            hash = "sha256-TlGRFubXFy7rgJmZVyQXsY/WItpWnnr2Fgm6hSyrpog=";
          })
          (pkgs.fetchpatch2 {
            name = "unbreak-svt-av1-3.0.0.patch";
            url = "https://git.ffmpeg.org/gitweb/ffmpeg.git/patch/d1ed5c06e3edc5f2b5f3664c80121fa55b0baa95";
            hash = "sha256-2NVkIhQVS1UQJVYuDdeH+ZvWYKVbtwW9Myu5gx7JnbA=";
          })
          (pkgs.fetchpatch2 {
            name = "svt-av1-4.0.0-compat.patch";
            url = "https://git.ffmpeg.org/gitweb/ffmpeg.git/patch/a5d4c398b411a00ac09d8fe3b66117222323844c";
            hash = "sha256-peIXXU5+5DRQc3Xdpz5V+xIN7Vohs0Dlal6mHiMryXc=";
          })
          (pkgs.fetchpatch2 {
            name = "dvdsubenc-byte-alignment.patch";
            url = "https://git.ffmpeg.org/gitweb/ffmpeg.git/patch/8702f12c9daa199cc4d7c17164b13c3cdcdc2436";
            hash = "sha256-TxBJ8tZUILIbfcpt8PnRYj5uVFO3ZYafOx7PiV3fiuU=";
          })
        ];
    });
  };
  programs.alvr.openFirewall = true;
  # doesn't build with 6.15 kernel currently, and not in use
  # hardware.xone.enable = true;

}
