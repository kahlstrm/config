{
  config,
  lib,
  pkgs,
  ...
}:
let
  user = config.home.username;
  allow = [
    "read_file(/etc/profiles/per-user/${user})"
    "read_file(/nix/store)"
    "read_file(/run/current-system/sw)"
  ]
  ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
    "read_file(/private/etc/profiles/per-user/${user})"
  ];
in
{
  # Merge Nix store and profile read permissions into Antigravity's settings so its terminal
  # sandbox can execute the user's Nix-managed shell while keeping user settings editable.
  home.activation.antigravitySettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ -z "''${DRY_RUN:-}" ]; then
      ${import ../../lib/antigravity-settings.nix {
        inherit lib allow;
        jq = lib.getExe pkgs.jq;
        home = config.home.homeDirectory;
      }}
    fi
  '';
}
