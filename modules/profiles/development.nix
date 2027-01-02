{
  pkgs,
  lib,
  isLinux,
  ...
}:
{
  imports = [ ../codex.nix ];
  home-manager.sharedModules = [ ../home-manager/development.nix ];
  environment.systemPackages =
    with pkgs;
    [
      gh
      agenix
      shellcheck
      nodejs_24
      pnpm
      python3
      gnumake
      just
      nixfmt
      tlrc
      actionlint
    ]
    ++ lib.optional isLinux bubblewrap;
}
