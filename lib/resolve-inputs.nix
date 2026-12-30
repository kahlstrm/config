{
  stable,
  inputs,
  system,
}:
let
  platform = inputs.nixpkgs-unstable-nixos.lib.systems.elaborate system;
  inherit (platform) isDarwin isLinux;
  darwin = if stable then inputs.darwin-stable else inputs.darwin-unstable;
  nixarr = if stable then inputs.nixarr-stable else inputs.nixarr-unstable;
  os-short = if isDarwin then "darwin" else "nixos";
  nix-index-database = inputs."nix-index-database-${os-short}";
  nixpkgs-stable = inputs."nixpkgs-stable-${os-short}";
  nixpkgs-unstable = inputs."nixpkgs-unstable-${os-short}";
  nixpkgs = if stable then nixpkgs-stable else nixpkgs-unstable;
  lanzaboote = if stable then inputs.lanzaboote-stable else inputs.lanzaboote-unstable;
  home-manager =
    if stable then
      inputs."home-manager-stable-${os-short}"
    else
      inputs."home-manager-unstable-${os-short}";
in
{
  inherit
    isDarwin
    isLinux
    nixpkgs-stable
    nixpkgs-unstable
    nix-index-database
    os-short
    lanzaboote
    nixarr
    ;
  systemFunc = if isDarwin then darwin.lib.darwinSystem else nixpkgs.lib.nixosSystem;
  home-manager = if isDarwin then home-manager.darwinModules else home-manager.nixosModules;
  inherit (nixpkgs) lib;
}
