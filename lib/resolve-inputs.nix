{
  inputs,
  system,
}:
let
  platform = inputs.nixpkgs-unstable-nixos.lib.systems.elaborate system;
  inherit (platform) isDarwin isLinux;
  os-short = if isDarwin then "darwin" else "nixos";
  nix-index-database = inputs."nix-index-database-${os-short}";
  nixpkgs = inputs."nixpkgs-unstable-${os-short}";
  home-manager = inputs."home-manager-unstable-${os-short}";
in
{
  inherit
    isDarwin
    isLinux
    nix-index-database
    os-short
    ;
  inherit (inputs) lanzaboote nixarr;
  systemFunc = if isDarwin then inputs.darwin-unstable.lib.darwinSystem else nixpkgs.lib.nixosSystem;
  home-manager = if isDarwin then home-manager.darwinModules else home-manager.nixosModules;
  inherit (nixpkgs) lib;
}
