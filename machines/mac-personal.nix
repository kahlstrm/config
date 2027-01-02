{
  pkgs,
  currentSystemUser,
  ...
}:
{
  imports = [ ../modules/profiles/workstation.nix ];

  system.stateVersion = 5;

  homebrew = {
    casks = [
      "vlc"
      "sidequest"
      "winbox"
      "bambu-studio"
      "signal"
      "moonlight"
      "virtual-desktop-streamer"
      "amp-app"
    ];
    masApps = {
      "telegram" = 747648890;
      "slack" = 803453959;
      "wireguard" = 1451685025;
      "utm" = 1538878817;
    };
  };

  home-manager.users.${currentSystemUser}.home.packages = with pkgs; [
    atlas
    turso-cli
    mongodb-tools
    mongosh
    beamPackages.erlang
    gleam
    azure-cli
  ];
}
