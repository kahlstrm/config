{ inputs }:
{
  pkgs,
  username ? "tester",
  devEnabled ? true,
  guiEnabled ? true,
  settings ? { },
  cloudEnabled ? true,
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
    toolchainEnabled = devEnabled && guiEnabled;
    inherit
      isDarwin
      isLinux
      devEnabled
      cloudEnabled
      osConfig
      guiEnabled
      nix-index-database
      ;
    currentSystemName = "test-${if isDarwin then "darwin" else "linux"}";
    currentSystemUser = username;
    currentSystemEmail = "test@example.com";
    personalEmail = "test@example.com";
    useOutOfStoreSymlink = false;
    flakeRoot = ../../.;
  };
  modules = [
    ../../modules/home-manager
    {
      home.username = username;
      home.homeDirectory = "${if isDarwin then "/Users" else "/home"}/${username}";
    }
    settings
  ];
}).config
