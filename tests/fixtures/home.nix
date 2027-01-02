{ inputs }:
{
  pkgs,
  username ? "tester",
  profiles ? [
    ../../modules/home-manager/development.nix
    ../../modules/home-manager/toolchain.nix
    ../../modules/home-manager/cloud.nix
    ../../modules/home-manager/desktop.nix
  ],
  settings ? { },
  osConfig ? { },
}:
let
  inherit
    (import ../../lib/resolve-inputs.nix {
      inherit inputs;
      system = pkgs.stdenv.hostPlatform.system;
    })
    isDarwin
    isLinux
    nix-index-database
    os-short
    ;
  hmInput = inputs."home-manager-unstable-${os-short}";
in
(hmInput.lib.homeManagerConfiguration {
  inherit pkgs;
  extraSpecialArgs = {
    inherit
      isDarwin
      isLinux
      osConfig
      nix-index-database
      ;
    currentSystemName = "test-${if isDarwin then "darwin" else "linux"}";
    currentSystemUser = username;
    currentSystemEmail = "test@example.com";
    personalEmail = "test@example.com";
    flakeRoot = ../../.;
  };
  modules = profiles ++ [
    ../../modules/home-manager
    {
      home.username = username;
      home.homeDirectory = "${if isDarwin then "/Users" else "/home"}/${username}";
    }
    settings
  ];
}).config
