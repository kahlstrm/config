{
  inputOverlays,
  inputs,
  flakeRootPath,
  personalEmail,
}:

name:
{
  system,
  user,
  email,
  # https://github.com/nix-community/lanzaboote/blob/master/docs/QUICK_START.md
  secureBoot ? false,
}:

let
  overlays = inputOverlays ++ import ./overlays.nix;
  # Resolves NixOS vs nix-darwin inputs and builders.
  inherit
    (import ./resolve-inputs.nix {
      inherit
        system
        inputs
        ;
    })
    isDarwin
    isLinux
    lib
    systemFunc
    nix-index-database
    os-short
    home-manager
    lanzaboote
    nixarr
    ;
  specialArgs = {
    inherit
      inputs
      isDarwin
      isLinux
      os-short
      nix-index-database
      personalEmail
      ;
    resolvedModules = {
      nixarr = nixarr.nixosModules.default;
      jovian = inputs.jovian.nixosModules.jovian;
      mdatp = inputs.mdatp.nixosModules.mdatp;
      nixos-hardware = inputs.nixos-hardware.nixosModules;
    };
    currentSystem = system;
    currentSystemName = name;
    currentSystemUser = user;
    currentSystemEmail = email;
    flakeRoot = flakeRootPath;
  };
in
systemFunc {
  inherit system specialArgs;
  modules = [
    {
      nixpkgs.overlays = overlays;
      nixpkgs.config.allowUnfree = true;
    }
    ../modules/nix-config
    ../modules/profiles/base.nix
    ../modules/shared.nix
    ../modules/${os-short}
    (import ./home-manager.nix { inherit home-manager specialArgs; })
    { home-manager.users.${user} = import ../modules/home-manager; }
    ../machines/${name}.nix
  ]
  ++ lib.optional isLinux inputs.agenix.nixosModules.default
  ++ lib.optionals secureBoot [
    lanzaboote.nixosModules.lanzaboote
    ../modules/lanzaboote.nix
  ];
}
